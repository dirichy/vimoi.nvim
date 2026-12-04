local M = {}
local api = vim.api
local source_map = require("vimoi.render.source_map")
local namespace = api.nvim_create_namespace("vimoi-merge-choice")

---Borrow source in a sized float; keep choices and pending text together.
---@param source integer
---@param trace VimoiSourceMapTrace
---@param candidates VimoiMergeEdit[]
---@param view? VimoiTemplateView
---@return VimoiMergeEdit?
function M.select(source, trace, candidates, view)
  local views = require("vimoi.compare")
  local target_win = view and views.window(view, "target")
  if view and target_win then
    local hunk = candidates[1].hunk
    local row = math.max(1, math.min(hunk.target_start_line, api.nvim_buf_line_count(view.target_buf)))
    api.nvim_win_set_cursor(target_win, { row, 0 })
    api.nvim_win_call(target_win, function()
      vim.cmd.normal({ "zv", bang = true })
    end)
  end
  local source_win = view and views.window(view, "source")
  if source_win then
    api.nvim_set_current_win(source_win)
  end
  local lines = vim.split(candidates[1].replacement, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end
  local preview = { { "Press a label to choose; Esc / Ctrl-C to skip", "Title" } }
  for index = 1, math.min(#lines, 4) do
    local line = lines[index]:gsub("\r", "\\r"):gsub("\t", "    ")
    if vim.fn.strchars(line) > 80 then
      line = vim.fn.strcharpart(line, 0, 77) .. "..."
    end
    preview[#preview + 1] = { line, "DiffAdd" }
  end
  if #lines > 4 then
    preview[#preview + 1] = { "...", "Comment" }
  end
  local width = math.max(1, math.min(100, vim.o.columns - 4))
  local available = math.max(2, math.min(24, vim.o.lines - 6))
  local header_height = math.min(#preview, math.max(1, available - 3))
  local height = math.max(1, math.min(18, available - header_height))
  local top = math.max(0, math.floor((vim.o.lines - header_height - height - 3) / 2))
  local left = math.floor((vim.o.columns - width) / 2)
  local header_buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(
    header_buf,
    0,
    -1,
    false,
    vim.tbl_map(function(line)
      return line[1]
    end, preview)
  )
  vim.bo[header_buf].bufhidden = "wipe"
  vim.bo[header_buf].modifiable = false
  for row, line in ipairs(preview) do
    api.nvim_buf_set_extmark(header_buf, namespace, row - 1, 0, { line_hl_group = line[2] })
  end
  local header = api.nvim_open_win(header_buf, false, {
    relative = "editor",
    width = width,
    height = header_height,
    row = top,
    col = left,
    style = "minimal",
    border = { "╭", "─", "╮", "│", "┤", "─", "├", "│" },
    title = " Choose insertion ",
    title_pos = "center",
    focusable = false,
    noautocmd = true,
  })
  local win = api.nvim_open_win(source, true, {
    relative = "editor",
    width = width,
    height = height,
    row = top + header_height + 2,
    col = left,
    style = "minimal",
    border = { "", "", "", "│", "╯", "─", "╰", "│" },
    noautocmd = true,
  })
  vim.wo[header].wrap = false
  vim.wo[win].diff = false
  vim.wo[win].foldenable = false
  vim.wo[win].wrap = false
  local keys = "asdfghjklqwertyuiopzxcvbnm"
  local label_width = 1
  while #candidates > (#keys) ^ label_width do
    label_width = label_width + 1
  end
  local labels, first_row, first_col = {}, 0, 0
  local source_end = #trace.source - (trace.source:sub(-1) == "\n" and 1 or 0)
  for index, candidate in ipairs(candidates) do
    local label, number = "", index - 1
    for _ = 1, label_width do
      local digit = number % #keys + 1
      label, number = keys:sub(digit, digit) .. label, math.floor(number / #keys)
    end
    labels[label] = candidate
    local row, col = source_map.byte_to_position(trace, "source", math.min(candidate.start_byte, source_end))
    if index == 1 then
      first_row, first_col = row, col
    end
    api.nvim_buf_set_extmark(source, namespace, row, col, {
      virt_text = { { " " .. label .. " ", "IncSearch" } },
      virt_text_pos = "inline",
      priority = 200,
    })
  end
  api.nvim_win_set_cursor(win, { first_row + 1, first_col })
  vim.cmd.normal({ "zz", bang = true })
  vim.cmd.redraw()
  -- getchar handles modal input; validate the operation only after it returns.
  local ok, selected = pcall(function()
    local label = ""
    for _ = 1, label_width do
      local key = vim.fn.getchar()
      key = type(key) == "number" and vim.fn.nr2char(key) or key
      if not keys:find(key, 1, true) then
        return
      end
      label = label .. key
    end
    return labels[label]
  end)
  if api.nvim_buf_is_valid(source) then
    api.nvim_buf_clear_namespace(source, namespace, 0, -1)
  end
  if api.nvim_win_is_valid(header) then
    api.nvim_win_close(header, true)
  end
  if api.nvim_win_is_valid(win) then
    api.nvim_win_close(win, true)
  elseif ok then
    selected = nil
  end
  vim.cmd.redraw()
  if ok then
    return selected
  end
  if not tostring(selected):find("Interrupt", 1, true) then
    error(selected, 0)
  end
end

return M
