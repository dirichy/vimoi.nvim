dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, highlight = { mode = "disabled" } })
local api = require("vimoi.api")
local original, calls = api.hover, 0
api.hover = function()
  calls = calls + 1
end
local function template()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(buf)
  return buf
end
local buf = template()
vim.bo.filetype = "gotmpl"
local mapping = vim.fn.maparg("K", "n", false, true)
assert(mapping.buffer == 1 and mapping.desc == "Host documentation or rendered tag preview")
mapping.callback()
assert(calls == 1)
-- Repeated FileType events preserve a user's later replacement.
local custom = function() end
vim.keymap.set("n", "K", custom, { buffer = buf })
vim.api.nvim_exec_autocmds("FileType", { buffer = buf })
assert(vim.fn.maparg("K", "n", false, true).callback == custom)
-- Global and buffer-local custom mappings both take precedence.
vim.keymap.set("n", "K", custom)
template()
vim.bo.filetype = "gotmpl"
assert(vim.fn.maparg("K", "n", false, true).buffer == 0)
vim.keymap.del("n", "K")
buf = template()
vim.keymap.set("n", "K", custom, { buffer = buf })
vim.bo.filetype = "gotmpl"
assert(vim.fn.maparg("K", "n", false, true).callback == custom)
-- A custom keywordprg keeps the native K behavior.
template()
vim.bo.keywordprg = ":echo"
vim.bo.filetype = "gotmpl"
assert(vim.fn.maparg("K", "n") == "")
template()
vim.bo.filetype = "lua"
assert(vim.fn.maparg("K", "n") == "", "host buffers must keep native LSP defaults")
api.hover = original
