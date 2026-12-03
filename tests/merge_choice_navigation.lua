---@diagnostic disable: duplicate-set-field -- Observe modal labels and preview; cancel without modifying source.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local api = vim.api
local util = require("vimoi.core.util")
local renderer = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local lines = { "header: true", "{{ if true }}", "first: true", "{{ end }}" }
for index = 1, 60 do
  lines[#lines + 1] = "keep_" .. index .. ": true"
end
vim.list_extend(lines, { "{{ if true }}", "second: true", "{{ end }}", "footer: true" })
local source_text = table.concat(lines, "\n") .. "\n"
local trace = assert(await(renderer.trace, source_text))
local target_text =
  trace.output:gsub("first: true\n", "first: true\nnew: first\n"):gsub("second: true\n", "second: true\nnew: second\n")
local source, target = api.nvim_create_buf(true, false), api.nvim_create_buf(true, false)
util.set_buffer_text(source, source_text)
util.set_buffer_text(target, target_text)
api.nvim_set_current_buf(source)
require("vimoi.api").diff_buffers(source, target, { filetype = "yaml" })
dofile("tests/helpers/diff.lua")()
local view = assert(require("vimoi.compare").current())
api.nvim_set_current_win(view.target_win)
api.nvim_win_set_cursor(view.source_win, { 1, 0 })
api.nvim_win_set_cursor(view.target_win, { 1, 0 })
local selected_rows, target_rows, choice_windows = {}, {}, {}
local getchar = vim.fn.getchar
local namespace = api.nvim_create_namespace("vimoi-merge-choice")
api.nvim_win_set_width(view.source_win, 20)
local header_buffers = {}
local function header_preview()
  for _, win in ipairs(api.nvim_list_wins()) do
    local config = api.nvim_win_get_config(win)
    if config.relative == "editor" and not config.focusable then
      local buf = api.nvim_win_get_buf(win)
      return win, buf, api.nvim_buf_get_lines(buf, 0, -1, false)
    end
  end
  error("missing fixed hunk header")
end
vim.fn.getchar = function()
  local win = api.nvim_get_current_win()
  local config = api.nvim_win_get_config(win)
  assert(config.relative == "editor" and api.nvim_win_get_buf(win) == source, "choice did not reuse source in a float")
  assert(config.width > api.nvim_win_get_width(view.source_win), "choice depended on the narrow source window")
  assert(not vim.wo[win].diff and not vim.wo[win].foldenable and not vim.wo[win].wrap)
  choice_windows[#choice_windows + 1] = win
  local marks = api.nvim_buf_get_extmarks(source, namespace, 0, -1, { details = true })
  local labels = vim.tbl_filter(function(mark)
    return mark[4].virt_text ~= nil
  end, marks)
  assert(#labels > 1)
  local position = api.nvim_win_get_cursor(0)
  assert(position[1] == labels[1][2] + 1 and position[2] == labels[1][3], "choice did not jump to its first placement")
  assert(vim.fn.foldclosed(position[1]) == -1, "source issue stayed folded")
  for index, mark in ipairs(labels) do
    assert(mark[4].virt_text_pos == "inline" and mark[4].virt_text[1][2] == "IncSearch")
    assert(mark[4].virt_text[1][1] == " " .. ("asdf"):sub(index, index) .. " ")
    assert(vim.fn.foldclosed(mark[2] + 1) == -1, "candidate label stayed folded")
  end
  local target_row = api.nvim_win_get_cursor(view.target_win)[1]
  local line = api.nvim_buf_get_lines(target, target_row - 1, target_row, false)[1]
  assert(line == "new: first" or line == "new: second", "target did not jump to inserted hunk: " .. line)
  local header, buf, preview = header_preview()
  assert(api.nvim_win_get_config(header).row < config.row, "hunk header was not above source")
  assert(preview[2] == line, "header did not identify pending text")
  local highlights = api.nvim_buf_get_extmarks(buf, namespace, 0, -1, { details = true })
  assert(highlights[2][4].line_hl_group == "DiffAdd")
  choice_windows[#choice_windows + 1] = header
  header_buffers[#header_buffers + 1] = buf
  selected_rows[#selected_rows + 1] = position[1]
  target_rows[#target_rows + 1] = target_row
  assert(util.buffer_text(source) == source_text, "choice preview modified source")
  return 27
end
local result = assert(require("vimoi.api").put_all())
assert(result.merged == 0 and result.skipped == 2)
for _, win in ipairs(choice_windows) do
  assert(not api.nvim_win_is_valid(win), "choice window leaked")
end
for _, buf in ipairs(header_buffers) do
  assert(not api.nvim_buf_is_valid(buf), "temporary header buffer leaked")
end
assert(api.nvim_win_get_width(view.source_win) == 20, "choice resized source window")
assert(#selected_rows == 2 and selected_rows[2] - selected_rows[1] > 50, vim.inspect(selected_rows))
assert(target_rows[2] - target_rows[1] > 50)
assert(vim.bo.buftype == "quickfix", "skipped choices did not end in quickfix")
assert(util.buffer_text(source) == source_text)

assert(#api.nvim_buf_get_extmarks(source, namespace, 0, -1, {}) == 0, "cancelled labels leaked")

-- Ctrl-C/interrupt clears the same marks and leaves source unchanged.
vim.fn.getchar = function()
  error("Vim:Interrupt")
end
api.nvim_set_current_win(view.source_win)
local cancelled = await(require("vimoi.merge.apply").apply, source, trace, target_text, { view = view })
assert(cancelled.merged == 0 and util.buffer_text(source) == source_text)
assert(#api.nvim_buf_get_extmarks(source, namespace, 0, -1, {}) == 0, "interrupted labels leaked")

-- Real getchar processes queued input; a long Unicode preview truncates safely.
local inserted = string.rep("内容", 60) .. "\nline2\nline3\nline4\nline5\nline6\n"
target_text = trace.output:gsub("first: true\n", "first: true\n" .. inserted)
util.set_buffer_text(target, target_text)
api.nvim_set_current_win(view.source_win)
vim.fn.getchar = getchar
local observed
vim.defer_fn(function()
  api.nvim_feedkeys("a", "nt", false)
  local _, _, preview = header_preview()
  observed = preview
end, 10)
local merged = await(require("vimoi.merge.apply").apply, source, trace, target_text, { view = view })
assert(merged.trace.output == target_text)
assert(observed, "getchar did not process scheduled input")
assert(#observed == 6 and observed[6] == "...", "long preview did not omit extra lines")
assert(vim.fn.strchars(observed[2]) == 80 and observed[2]:sub(-3) == "...")
assert(#api.nvim_buf_get_extmarks(source, namespace, 0, -1, {}) == 0, "accepted labels leaked")
for _, win in ipairs(api.nvim_list_wins()) do
  assert(api.nvim_win_get_config(win).relative == "", "choice float leaked")
end
