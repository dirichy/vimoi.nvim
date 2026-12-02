local M = {}
local api = vim.api
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local util = require("vimoi.core.util")

---Show host documentation for static text or rendered preview for a template tag.
---@param opts? vim.lsp.buf.hover.Opts
function M.hover(opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  local function report(message)
    if not opts.silent then
      util.notify(message, "hover", vim.log.levels.INFO)
    end
  end
  local source, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  if vim.bo[source].filetype ~= "gotmpl" then
    report("hover requires a gotmpl source buffer")
    return
  end
  local trace = sessions.rebuild(source)
  if not trace then
    report("no current rendered output; wait for template checks or open preview")
    return
  end
  local state = sessions.get(source)
  local map, output = assert(state.map), state.buf
  local cursor = api.nvim_win_get_cursor(win)
  local byte = source_map.position_to_byte(map, "source", cursor[1] - 1, cursor[2])
  local tag_first, tag_last = source_map.first_tag_output(map, assert(byte))
  if tag_first and tag_last > tag_first then
    local text = trace.output:sub(tag_first + 1, tag_last)
    local lines = vim.split(text, "\n", { plain = true })
    if lines[#lines] == "" then
      table.remove(lines)
    end
    vim.lsp.util.open_floating_preview(
      lines,
      vim.bo[output].filetype ~= "" and vim.bo[output].filetype or "plaintext",
      vim.tbl_extend("force", {
        border = "rounded",
        title = " Rendered preview ",
        title_pos = "center",
      }, opts, { focus_id = "vimoi.hover" })
    )
    return
  end
  local first, _, literal = source_map.first_output_span(map, assert(byte))
  if not first or not literal then
    return
  end
  local row, col = source_map.byte_to_position(map, "output", first)
  local line = api.nvim_buf_get_lines(output, row, row + 1, false)[1] or ""
  local tick = api.nvim_buf_get_changedtick(output)
  if #vim.lsp.get_clients({ bufnr = output, method = "textDocument/hover" }) == 0 then
    report("no attached host LSP supports hover")
    return
  end
  vim.lsp.buf_request_all(output, "textDocument/hover", function(client)
    return {
      textDocument = { uri = vim.uri_from_bufnr(output) },
      position = { line = row, character = vim.str_utfindex(line, client.offset_encoding, col, false) },
    }
  end, function(results)
    if
      api.nvim_get_current_win() ~= win
      or api.nvim_get_current_buf() ~= source
      or not sessions.is_current(source, map)
      or api.nvim_buf_get_changedtick(output) ~= tick
      or not vim.deep_equal(api.nvim_win_get_cursor(win), cursor)
    then
      return
    end
    local responses = {}
    for client_id, response in pairs(results) do
      if response.err then
        vim.lsp.log.error(response.err.code, response.err.message)
      elseif response.result and response.result.contents then
        responses[#responses + 1] = { id = client_id, contents = response.result.contents }
      end
    end
    table.sort(responses, function(a, b)
      return a.id < b.id
    end)
    local lines, filetype = {}, "markdown"
    for _, response in ipairs(responses) do
      local contents = response.contents
      local plaintext = type(contents) == "table" and contents.kind == "plaintext"
      local text = plaintext and vim.split(contents.value or "", "\n")
        or vim.lsp.util.convert_input_to_markdown_lines(contents)
      if #responses == 1 and plaintext then
        filetype = "plaintext"
      elseif #responses > 1 and plaintext then
        text = vim.list_extend({ "```" }, text)
        text[#text + 1] = "```"
      end
      if #text > 0 and table.concat(text):find("%S") then
        if #lines > 0 then
          lines[#lines + 1] = "---"
        end
        vim.list_extend(lines, text)
      end
    end
    if #lines == 0 then
      report("no information available")
      return
    end
    -- Results belong to output coordinates; show documentation in source without
    -- passing the server's range to source highlighting.
    vim.lsp.util.open_floating_preview(
      lines,
      filetype,
      vim.tbl_extend("force", opts, {
        focus_id = "vimoi.hover",
      })
    )
  end)
end

return M
