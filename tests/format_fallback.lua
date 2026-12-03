local util = require("vimoi.core.util")
local api = require("vimoi.api")
local calls = 0
local function formatter(buf)
  calls = calls + 1
  assert(vim.api.nvim_get_current_buf() == buf and vim.bo[buf].filetype == "lua")
  util.set_buffer_text(buf, util.buffer_text(buf):gsub("local x=1", "local x = 1"))
end
dofile("tests/helpers/setup.lua")({ format = { formatter = formatter, format_on_save = true } })
local current = vim.api.nvim_get_current_buf()
local buf = vim.api.nvim_create_buf(true, false)
vim.bo[buf].filetype = "lua"
util.set_buffer_text(buf, "local x=1\n")
assert(api.format({ buf = buf, mode = "interactive" }))
assert(util.buffer_text(buf) == "local x = 1\n" and calls == 1)
assert(vim.api.nvim_get_current_buf() == current, "formatting changed the current buffer")
assert(package.loaded["vimoi.render"] == nil and package.loaded["vimoi.render.source_map"] == nil)
assert(api.format({ buf = buf }) == false and calls == 2)
assert(api.format({
  buf = buf,
  formatter = function()
    return true
  end,
}) == false)
-- Template flags and modes do not prevent ordinary-file formatting.
util.set_buffer_text(buf, "local x=1\n")
assert(api.format({ buf = buf, gotmpl = false, mode = "partial" }))
vim.api.nvim_set_current_buf(buf)
util.set_buffer_text(buf, "local x=1\n")
vim.cmd.VimoiFormat()
assert(util.buffer_text(buf) == "local x = 1\n")
local before_calls = calls
assert(api.format({ formatter = false }) == false and calls == before_calls)
vim.bo[buf].readonly = true
assert(api.format() == nil and calls == before_calls)
vim.bo[buf].readonly = false
vim.bo[buf].modifiable = false
assert(api.format() == nil and calls == before_calls)
vim.bo[buf].modifiable = true
for _, fail in ipairs({
  function()
    return false, "formatter cancelled"
  end,
  function()
    error("formatter failed")
  end,
}) do
  local before = util.buffer_text(buf)
  assert(api.format({ formatter = fail }) == nil and util.buffer_text(buf) == before)
end
assert(vim.fn.execute("messages"):find("formatter cancelled", 1, true))
-- Ordinary files retain their formatter's native edits/undo behavior; no draft rollback.
assert(api.format({
  formatter = function(output)
    util.set_buffer_text(output, "formatter's partial edit\n")
    return false, "formatter stopped after editing"
  end,
}) == nil)
assert(util.buffer_text(buf) == "formatter's partial edit\n")
assert(package.loaded["vimoi.render"] == nil)
print("Ordinary formatting: shared formatter, buffer context, command, modes, errors and native edits verified")

-- Save formatting runs on every write, formats before disk I/O, and never prompts.
local path = vim.fn.tempname() .. ".lua"
vim.api.nvim_buf_set_name(buf, path)
util.set_buffer_text(buf, "local x=1\n")
vim.cmd.write()
assert(vim.fn.readfile(path)[1] == "local x = 1")
local original_format = api.format
local saves = 0
api.format = function(opts)
  assert(opts.buf == buf and opts.mode == "atomic")
  saves = saves + 1
  return true
end
vim.cmd.write()
vim.cmd.write()
assert(saves == 2, "save formatting autocmd removed itself after success")
api.format = original_format
assert(not pcall(api.format, { format_on_save = true }))
vim.fn.delete(path)
