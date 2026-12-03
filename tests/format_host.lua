dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local api = require("vimoi.api")
local function settle(buf, state)
  assert(
    vim.wait(3000, function()
      return sessions.is_current(buf, state.map)
    end, 5),
    "formatted output did not rebuild"
  )
end
local function fixture()
  local buf = vim.api.nvim_create_buf(false, true)
  local source = "{{if true}}\nlocal x=1\n{{end}}\n"
  util.set_buffer_text(buf, source)
  local state = sessions.update(buf, assert(await(source_map.trace, source)))
  require("vimoi.editor.highlight").configure_template_buffer(buf, "lua")
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("let &undolevels = &undolevels")
  end)
  return buf, state, source
end
local failure, calls
calls = 0
local function format_host(buf)
  calls = calls + 1
  assert(buf == vim.api.nvim_get_current_buf() and vim.bo[buf].filetype == "lua")
  assert(vim.bo[buf].modifiable and not vim.bo[buf].readonly)
  util.set_buffer_text(buf, util.buffer_text(buf):gsub("local x=1", "local x = 1"))
  if failure == "return" then
    return false, "formatter failure"
  elseif failure == "throw" then
    error("formatter failure")
  end
  -- No return is success; changes are determined from the buffer text.
end
local buf, state, source = fixture()
assert(api.format({ buf = buf, gotmpl = false, formatter = format_host }))
assert(util.buffer_text(buf) == source:gsub("local x=1", "local x = 1"))
settle(buf, state)
assert(api.format({ buf = buf, gotmpl = false, formatter = format_host }) == false)
settle(buf, state)
-- Host first, then tags; one undo restores the complete combined result.
buf, state, source = fixture()
assert(api.format({ buf = buf, formatter = format_host }))
assert(util.buffer_text(buf) == "{{ if true}}\nlocal x = 1\n{{ end}}\n")
vim.api.nvim_buf_call(buf, function()
  vim.cmd.undo()
end)
assert(util.buffer_text(buf) == source, "combined formatting did not share an undo step")
-- Both failure forms discard draft edits and stop tag formatting.
for _, kind in ipairs({ "return", "throw" }) do
  buf, state, source = fixture()
  failure = kind
  assert(api.format({ buf = buf, formatter = format_host }) == nil)
  settle(buf, state)
  assert(util.buffer_text(buf) == source and util.buffer_text(state.buf) == assert(sessions.snapshot(buf)).output)
  assert(vim.bo[state.buf].readonly and not vim.bo[state.buf].modifiable and not state.editing)
end
failure = nil
local before_calls = calls
assert(api.format({ buf = buf }))
assert(calls == before_calls and util.buffer_text(buf) == "{{ if true}}\nlocal x=1\n{{ end}}\n")
assert(api.format({ buf = buf, gotmpl = false, formatter = false }) == false)
-- true is also success, not a claim that edits occurred.
buf, state, source = fixture()
assert(api.format({
  buf = buf,
  gotmpl = false,
  formatter = function(output)
    format_host(output)
    return true
  end,
}))
assert(util.buffer_text(buf) == source:gsub("local x=1", "local x = 1"))
settle(buf, state)
assert(api.format({
  buf = buf,
  gotmpl = false,
  formatter = function()
    return true
  end,
}) == false)
print("Host formatter callback: output context, no-op, composition, undo and failure recovery verified")
