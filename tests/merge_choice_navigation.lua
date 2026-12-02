---@diagnostic disable: duplicate-set-field -- Observe real picker entry context; cancel without modifying source.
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
local selected_rows, target_rows = {}, {}
vim.ui.select = function(items, _, done)
  assert(#items > 1)
  assert(api.nvim_get_current_win() == view.source_win, "picker did not focus source")
  local row, col = renderer.byte_to_position(trace, "source", items[1].start_byte)
  local position = api.nvim_win_get_cursor(view.source_win)
  assert(position[1] == row + 1 and position[2] == col, "picker did not jump to its source placement")
  assert(vim.fn.foldclosed(position[1]) == -1, "source issue stayed folded")
  local target_row = api.nvim_win_get_cursor(view.target_win)[1]
  local line = api.nvim_buf_get_lines(target, target_row - 1, target_row, false)[1]
  assert(line == "new: first" or line == "new: second", "target did not jump to the inserted hunk: " .. line)
  selected_rows[#selected_rows + 1] = position[1]
  target_rows[#target_rows + 1] = target_row
  assert(util.buffer_text(source) == source_text, "navigating the picker modified source")
  done(nil)
end
local result = assert(require("vimoi.api").readd())
assert(result.merged == 0 and result.skipped == 2)
assert(#selected_rows == 2 and selected_rows[2] - selected_rows[1] > 50, vim.inspect(selected_rows))
assert(target_rows[2] - target_rows[1] > 50)
assert(vim.bo.buftype == "quickfix", "skipped choices did not end in quickfix")
assert(util.buffer_text(source) == source_text)
