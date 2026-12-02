---@diagnostic disable: duplicate-set-field -- Controlled provider responses, including failures after mutation.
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
  vim.bo[buf].filetype, vim.bo[state.buf].filetype = "gotmpl", "lua"
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("let &undolevels = &undolevels")
  end)
  return buf, state, source
end
local fail, calls = false, 0
package.loaded.conform = {
  format = function(opts, callback)
    calls = calls + 1
    assert(opts.async == false and opts.bufnr == vim.api.nvim_get_current_buf())
    assert(opts.formatters == nil and opts.lsp_format == nil, "provider configuration was overridden")
    local buf = opts.bufnr
    local text = util.buffer_text(buf):gsub("local x=1", "local x = 1")
    util.set_buffer_text(buf, text)
    callback(fail and "formatter failure" or nil)
  end,
}
local buf, state, source = fixture()
assert(api.format({ buf = buf, gotmpl = false, host = { provider = "conform" } }))
assert(util.buffer_text(buf) == source:gsub("local x=1", "local x = 1"))
settle(buf, state)
assert(api.format({ buf = buf, gotmpl = false, host = { provider = "conform" } }) == false)
assert(not pcall(api.format, function() end), "public API still accepts arbitrary callbacks")
assert(not pcall(api.format, { host = { provider = "other" } }))
-- Host first, then tags; one undo restores the complete combined result.
buf, state, source = fixture()
assert(api.format({ buf = buf, host = { provider = "conform" } }))
assert(util.buffer_text(buf) == "{{ if true}}\nlocal x = 1\n{{ end}}\n")
vim.api.nvim_buf_call(buf, function()
  vim.cmd.undo()
end)
assert(util.buffer_text(buf) == source, "combined formatting did not share an undo step")
-- Host failure must not proceed with tag formatting.
buf, state, source = fixture()
fail = true
assert(api.format({ buf = buf, host = { provider = "conform" } }) == nil)
settle(buf, state)
assert(util.buffer_text(buf) == source and util.buffer_text(state.buf) == assert(sessions.snapshot(buf)).output)
fail = false
local before_calls = calls
assert(api.format({ buf = buf }))
assert(calls == before_calls and util.buffer_text(buf) == "{{ if true}}\nlocal x=1\n{{ end}}\n")
assert(api.format({ buf = buf, gotmpl = false, host = false }) == false)
buf, state, source = fixture()
assert(api.format({ buf = buf, gotmpl = false, host = { provider = "conform" } }))
assert(util.buffer_text(buf) == source:gsub("local x=1", "local x = 1"))
settle(buf, state)
-- LSP failures are returned to the re-add transaction, rather than only notified.
local clients = vim.lsp.get_clients
local response = { err = { message = "server failure" } }
vim.lsp.get_clients = function(opts)
  assert(opts.bufnr == state.buf and opts.name == "chosen" and opts.method == "textDocument/formatting")
  return {
    {
      offset_encoding = "utf-16",
      request_sync = function(_, method, params, timeout, output)
        assert(method == "textDocument/formatting" and timeout == 1234 and output == state.buf)
        assert(params.textDocument.uri == vim.uri_from_bufnr(output))
        return response, response == nil and "timeout" or nil
      end,
    },
  }
end
local opts = { buf = buf, gotmpl = false, host = { provider = "lsp", name = "chosen", timeout_ms = 1234 } }
local before = util.buffer_text(buf)
assert(api.format(opts) == nil and util.buffer_text(buf) == before)
settle(buf, state)
response = nil
assert(api.format(opts) == nil and util.buffer_text(buf) == before)
settle(buf, state)
response = { result = {} }
assert(api.format(opts) == false)
vim.lsp.get_clients = clients
print(
  "Formatting API: restricted providers, defaults, composition, one undo, provider errors and host-failure short circuit verified"
)
