local M = {}
local util = require("vimoi.core.util")
local buffer_edits = require("vimoi.core.buffer_edits")

local blocks = { if_action = true, range_action = true, with_action = true, define_action = true, block_action = true }
local keywords =
  { ["if"] = true, range = true, with = true, define = true, block = true, ["else"] = true, ["end"] = true }

---Build template indentation edits without changing a buffer.
---@param source string
---@param width integer
---@param buf integer Buffer context for native tab display widths; text comes only from source.
---@return string? updated
---@return string? error
---@return VimoiBufferEdit[]? edits
local function format_text(source, width, buf)
  -- No boundary-only fallback: incomplete syntax must not drive formatting edits.
  local ok, parser = pcall(vim.treesitter.get_string_parser, source, "gotmpl")
  if not ok or not parser then
    return nil, "formatting requires the gotmpl Tree-sitter parser"
  end
  local tree = parser:parse()[1]
  if not tree or tree:root():has_error() then
    return nil, "template contains Tree-sitter parse errors"
  end
  local lines = util.text_lines(source)
  ---@type VimoiBufferEdit[]
  local edits = {}
  ---@param node TSNode
  ---@param depth integer
  local function collect(node, depth)
    local is_block = blocks[node:type()]
    local index = 0
    while index < node:child_count() do
      local child = node:child(index)
      ---@cast child TSNode
      if child:type() == "{{" or child:type() == "{{-" then
        local body = node:child(index + 1)
        local closing_index = index + 1
        while closing_index < node:child_count() do
          local closing_type = node:child(closing_index):type()
          if closing_type == "}}" or closing_type == "-}}" then
            break
          end
          closing_index = closing_index + 1
        end
        local closing = node:child(closing_index)
        if body and closing then
          local row, col = child:start()
          local end_row = closing:end_()
          local _, _, opening = child:start()
          local left_trim = child:type() == "{{-"
          local comment = body:type() == "comment"
          -- Control delimiters belong to the block's own level; ordinary
          -- actions directly inside its body belong one level deeper.
          local action_depth = depth + (is_block and not keywords[body:type()] and 1 or 0)
          -- The {{- token includes its required following whitespace in this
          -- grammar. Locate the padding from the literal delimiter instead.
          local first = opening + (left_trim and 3 or 2)
          local _, _, last = body:start()
          -- Only the first single-line action on a line. Trailing host text
          -- stays untouched; external indentation changes only under left trim.
          if
            row == end_row
            and (not comment or left_trim)
            and lines[row + 1]:sub(1, col):match("^[ \t]*$")
            and source:sub(first + 1, last):match("^[ \t]*$")
          then
            local padding = " "
            if left_trim then
              local indent = string.rep(" ", action_depth * width)
              if lines[row + 1]:sub(1, col) ~= indent then
                edits[#edits + 1] = { start_byte = opening - col, end_byte = opening, replacement = indent }
              end
            else
              local outer_width = vim.api.nvim_buf_call(buf, function()
                return vim.fn.strdisplaywidth(lines[row + 1]:sub(1, col))
              end)
              -- Preserve output-bearing indentation, even when it already
              -- exceeds the desired depth. One separating space is not indentation.
              padding = string.rep(" ", 1 + math.max(0, action_depth * width - outer_width))
            end
            -- Comments require their own delimiter spacing. Only their
            -- trim-consumed external indentation may change.
            if not comment and source:sub(first + 1, last) ~= padding then
              edits[#edits + 1] = { start_byte = first, end_byte = last, replacement = padding }
            end
          end
        end
        -- The entire expression is opaque, including strings containing fake actions.
        index = closing_index + 1
      else
        collect(child, depth + (is_block and 1 or 0))
        index = index + 1
      end
    end
  end
  collect(tree:root(), 0)
  local updated = source
  for index = #edits, 1, -1 do
    local edit = edits[index]
    updated = updated:sub(1, edit.start_byte) .. edit.replacement .. updated:sub(edit.end_byte + 1)
  end
  return updated, nil, edits
end

---Indent line-leading actions without changing rendered text or trim markers.
---@param buf? integer
---@return boolean? changed Nil on failure.
local function format_gotmpl(buf)
  buf = buf and buf ~= 0 and buf or vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable or vim.bo[buf].readonly then
    util.notify("buffer is not writable", "format", vim.log.levels.ERROR)
    return
  end
  local source = util.buffer_text(buf)
  local updated, err, edits = format_text(source, vim.api.nvim_buf_call(buf, vim.fn.shiftwidth), buf)
  if not updated then
    util.notify(assert(err), "format", vim.log.levels.ERROR)
    return
  end
  if updated == source then
    return false
  end
  buffer_edits.apply(buf, source, updated, assert(edits))
  return true
end

---@class VimoiHostFormatOptions
---@field provider? "lsp"|"conform" Required when enabling host without a configured provider.
---@field name? string LSP client name, required if several formatting clients match.
---@field timeout_ms? integer Provider timeout; omitted to use its normal default.

---Format the complete rendered document and re-add all changes or none.
---@param buf integer
---@param opts VimoiHostFormatOptions
---@return boolean? changed
local function format_host(buf, opts, mode)
  local function report(message)
    util.notify(message, "host format", vim.log.levels.WARN)
  end
  if vim.bo[buf].filetype ~= "gotmpl" then
    report("host formatting requires a gotmpl source buffer")
    return
  end
  local sessions = require("vimoi.render")
  local trace = sessions.rebuild(buf)
  if not trace then
    report("no current rendered output; wait for template checks or open preview")
    return
  end
  local view = require("vimoi.compare").current()
  if view and view.source_buf ~= buf then
    view = nil
  end
  local changed, err, issues, source_edits = sessions.edit_output(buf, assert(sessions.get(buf).map), function(output)
    if opts.provider == "conform" then
      local format_error
      ---@type { format: fun(opts: table, callback: fun(err: string?, changed?: boolean)): boolean }
      local conform = require("conform")
      conform.format({ bufnr = output, async = false, timeout_ms = opts.timeout_ms }, function(message)
        format_error = message
      end)
      return format_error == nil, format_error
    end
    local clients = vim.lsp.get_clients({ bufnr = output, method = "textDocument/formatting", name = opts.name })
    if #clients ~= 1 then
      return false, #clients == 0 and "no attached host LSP formatter" or "multiple host formatters; specify name"
    end
    local client = clients[1]
    local result, request_error = client:request_sync(
      "textDocument/formatting",
      vim.lsp.util.make_formatting_params(),
      opts.timeout_ms or 1000,
      output
    )
    if not result then
      return false, tostring(request_error)
    end
    if result.err then
      return false, result.err.message
    end
    if result.result then
      vim.lsp.util.apply_text_edits(result.result, output, client.offset_encoding)
    end
  end, { mode = mode, view = view })
  if err then
    report(err)
  elseif issues and #issues > 0 then
    report(("formatted static edits; %d edits require manual editing"):format(#issues))
  end
  if mode == "interactive" and (not err or issues and #issues > 0) then
    require("vimoi.editor.quickfix").show(buf, "format", trace, issues, source_edits)
  end
  return changed
end

---@class VimoiFormatConfig
---@field gotmpl? boolean Format template tags; defaults to true.
---@field mode? VimoiMergeMode Defaults to atomic.
---@field host? VimoiHostFormatOptions|false Host formatting runs first; disabled by default.

---@class VimoiFormatOptions: VimoiFormatConfig
---@field buf? integer Source buffer; defaults to the current buffer.

---Shared validation for setup defaults and per-call formatting options.
---@param opts VimoiFormatOptions
function M.validate(opts)
  vim.validate("format", opts, "table")
  for key in pairs(opts) do
    assert(
      key == "gotmpl" or key == "host" or key == "buf" or key == "mode",
      "unknown format option: " .. tostring(key)
    )
  end
  vim.validate("format.gotmpl", opts.gotmpl, "boolean", true)
  if opts.mode ~= nil then
    require("vimoi.merge.apply").validate(opts.mode)
  end
  if opts.host ~= nil and opts.host ~= false then
    vim.validate("format.host", opts.host, "table")
    for key in pairs(opts.host) do
      assert(key == "provider" or key == "name" or key == "timeout_ms", "unknown format.host option: " .. tostring(key))
    end
    assert(
      opts.host.provider == "lsp" or opts.host.provider == "conform",
      "format.host.provider must be 'lsp' or 'conform'"
    )
    vim.validate("format.host.name", opts.host.name, "string", true)
    if opts.host.timeout_ms ~= nil then
      local timeout = opts.host.timeout_ms
      assert(
        type(timeout) == "number" and timeout > 0 and timeout == math.floor(timeout),
        "format.host.timeout_ms must be a positive integer"
      )
    end
  end
  if opts.buf ~= nil then
    assert(
      type(opts.buf) == "number" and opts.buf >= 0 and opts.buf == math.floor(opts.buf),
      "format.buf must be a non-negative integer"
    )
  end
end

---@param opts? VimoiFormatOptions
---@return boolean? changed
local function format(opts)
  vim.validate("opts", opts, "table", true)
  local config = vim.tbl_deep_extend("force", require("vimoi").config.format, opts or {})
  M.validate(config)
  local buf = config.buf and config.buf ~= 0 and config.buf or vim.api.nvim_get_current_buf()
  local changed = false
  if config.host then
    local host_changed = format_host(buf, config.host, config.mode)
    if host_changed == nil then
      return
    end
    changed = host_changed
  end
  if config.gotmpl then
    local gotmpl_changed = format_gotmpl(buf)
    if gotmpl_changed == nil then
      return
    end
    changed = changed or gotmpl_changed
  end
  return changed
end

function M.format(opts)
  return util.async(format, opts)
end

return M
