dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local api, util = require("vimoi.api"), require("vimoi.core.util")
local views = require("vimoi.compare")
local original = 'first=old\nname={{ "alice" }}\nkeep=true\nlast=old\n'
local rendered = "first=old\nname=alice\nkeep=true\nlast=old\n"
local changed = "first=new\nname=alice\nkeep=true\nlast=new\n"
assert(api.readd == nil and vim.fn.exists(":VimoiReAdd") == 0)
assert(api.get_all() == nil and api.put_all() == nil, "all-hunk transfer opened a diff implicitly")
for _, side in ipairs({ "source", "target" }) do
  for _, direction in ipairs({ "get", "put" }) do
    vim.cmd.tabnew()
    local source, target = vim.api.nvim_create_buf(true, true), vim.api.nvim_create_buf(true, true)
    util.set_buffer_text(source, original)
    util.set_buffer_text(target, changed)
    for _, buf in ipairs({ source, target }) do
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("let &undolevels = &undolevels")
      end)
    end
    api.diff_buffers(source, target)
    dofile("tests/helpers/diff.lua")()
    local view = assert(views.current())
    vim.api.nvim_set_current_win(side == "source" and view.source_win or view.target_win)
    -- Cursor position must not limit a whole-diff operation.
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    local result = assert(api[direction .. "_all"]())
    assert(result.merged > 0 and result.skipped == 0)
    local to_target = (side == "source") == (direction == "put")
    assert(util.buffer_text(source) == (to_target and original or original:gsub("old", "new")))
    assert(util.buffer_text(target) == (to_target and rendered or changed))
    local receiver = to_target and target or source
    vim.api.nvim_set_current_buf(receiver)
    vim.cmd.undo()
    assert(util.buffer_text(receiver) == (to_target and changed or original), "whole transfer did not undo once")
    views.close(view)
  end
end
-- Preview is read-only and must not be promoted by a transfer command.
vim.cmd.tabnew()
local path = vim.fn.tempname() .. ".tmpl"
vim.fn.writefile({ "first=old" }, path)
api.preview({ source = path })
local view = assert(views.current())
assert(api.get_all() == nil and api.put_all() == nil)
assert(view.preview and not view.closed)
views.close(view)
vim.fn.delete(path)
