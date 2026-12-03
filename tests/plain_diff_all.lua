dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false } })
local api, util = require("vimoi.api"), require("vimoi.core.util")
for _, side in ipairs({ "left", "right" }) do
  for _, direction in ipairs({ "get", "put" }) do
    vim.cmd.tabnew()
    vim.bo.buftype = "nofile"
    local left = vim.api.nvim_get_current_buf()
    util.set_buffer_text(left, "first=left\nkeep\nlast=left\n")
    vim.cmd.vnew()
    vim.bo.buftype = "nofile"
    local right = vim.api.nvim_get_current_buf()
    util.set_buffer_text(right, "first=right\nkeep\nlast=right\n")
    local right_win = vim.api.nvim_get_current_win()
    vim.cmd.diffthis()
    vim.cmd.wincmd("p")
    local left_win = vim.api.nvim_get_current_win()
    vim.cmd.diffthis()
    vim.api.nvim_set_current_win(side == "left" and left_win or right_win)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd(direction == "get" and "VimoiDiffGetAll" or "VimoiDiffPutAll")
    local to_right = (side == "left") == (direction == "put")
    local expected = to_right and "first=left\nkeep\nlast=left\n" or "first=right\nkeep\nlast=right\n"
    assert(util.buffer_text(left) == expected and util.buffer_text(right) == expected)
    vim.api.nvim_set_current_win(to_right and right_win or left_win)
    vim.cmd.undo()
    assert(util.buffer_text(left) ~= util.buffer_text(right), "native all-hunk transfer did not undo once")
    vim.cmd("diffoff!")
  end
end
