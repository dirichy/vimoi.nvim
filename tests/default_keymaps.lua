local view_for_buffer = dofile("tests/helpers/view.lua")
local fixture = vim.fn.getcwd() .. "/tests/fixtures/environment"
vim.env.VIMOI_TEST_CONFIG = fixture .. "/empty.toml"
vim.env.VIMOI_TEST_SOURCE = fixture .. "/source"
vim.g.mapleader = " "
vim.opt.swapfile = false
local existing = function() end
vim.keymap.set("n", "<leader>cd", existing, { desc = "User mapping" })
local api = require("vimoi.api")
dofile("tests/helpers/setup.lua")({ chezmoi_executable = fixture .. "/chezmoi-wrapper.sh" })
assert(package.loaded["vimoi.compare"] == nil, "default setup must preserve lazy loading")
assert(vim.fn.maparg(" cd", "n", false, true).callback == existing, "setup replaced a user mapping")
for _, lhs in ipairs({ " cp", " ct", " cf", " cr", " ca", " cx" }) do
  assert(vim.fn.maparg(lhs, "n") == "", "setup installed an entry mapping: " .. lhs)
end

local util = require("vimoi.core.util")
local sessions = require("vimoi.compare")
local source, target = vim.fn.tempname() .. ".tmpl", vim.fn.tempname()
vim.fn.writefile({ "value=old" }, source)
vim.fn.writefile({ "value=new" }, target)
local source_buf = vim.fn.bufadd(source)
vim.keymap.set("n", "dP", existing, { buffer = source_buf, desc = "User buffer mapping" })
api.diff_files(source, target)
dofile("tests/helpers/diff.lua")()
local session = assert(view_for_buffer(source_buf))
vim.api.nvim_set_current_win(session.source_win)
for _, lhs in ipairs({ "gf", "gF" }) do
  assert(vim.fn.maparg(lhs, "n", false, true).buffer == 1, "default template navigation is missing")
end
vim.api.nvim_set_current_win(session.target_win)
assert(vim.fn.maparg("gf", "n") == "" and vim.fn.maparg("gF", "n") == "")
for _, win in ipairs({ session.source_win, session.target_win }) do
  vim.api.nvim_set_current_win(win)
  assert(vim.fn.maparg(" ca", "n") == "", "opening diff installed a global entry mapping")
  assert(vim.fn.maparg("do", "n", false, true).callback == api.get_hunk)
  assert(vim.fn.maparg("dp", "n", false, true).callback == api.put_hunk)
  assert(vim.fn.maparg("dO", "n", false, true).callback == api.get_all)
  assert(vim.fn.maparg("dP", "n", false, true).callback == api.put_all)
  assert(vim.fn.maparg("zo", "n", false, true).desc, "default diff folds are missing")
end
vim.fn.maparg("dP", "n", false, true).callback()
assert(util.buffer_text(source_buf) == "value=new\n")
sessions.close(session)
vim.api.nvim_set_current_win(session.source_win)
assert(vim.fn.maparg("dP", "n", false, true).callback == existing, "closing diff lost the user mapping")
assert(vim.fn.maparg("dO", "n") == "", "all-hunk mapping leaked after closing diff")
assert(vim.fn.maparg(" ca", "n") == "")

api.preview({ source = source })
local preview = assert(view_for_buffer(source_buf))
assert(preview.preview)
vim.api.nvim_set_current_win(preview.target_win)
assert(vim.fn.maparg("dO", "n") == "" and vim.fn.maparg("dP", "n") == "", "preview has write mappings")
assert(vim.fn.maparg(" ca", "n") == "")
sessions.close(preview)
vim.fn.delete(source)
vim.fn.delete(target)
