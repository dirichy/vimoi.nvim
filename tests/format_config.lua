dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  format = { gotmpl = false, host = { provider = "conform", timeout_ms = 77 } },
})
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local api = require("vimoi.api")
local configured = vim.deepcopy(require("vimoi").config.format)
assert(api.format_gotmpl == nil and api.format_host == nil, "separate public format entry points remain")
local calls, timeout = 0, 77
package.loaded.conform = {
  format = function(opts, callback)
    calls = calls + 1
    assert(opts.async == false and opts.timeout_ms == timeout)
    util.set_buffer_text(opts.bufnr, util.buffer_text(opts.bufnr):gsub("local x=1", "local x = 1"))
    callback(nil)
  end,
}
local original = "{{if true}}\nlocal x=1\n{{end}}\n"
local function fixture()
  local buf = vim.api.nvim_create_buf(false, true)
  util.set_buffer_text(buf, original)
  local state = sessions.update(buf, assert(await(source_map.trace, original)))
  vim.bo[buf].filetype, vim.bo[state.buf].filetype = "gotmpl", "lua"
  vim.api.nvim_set_current_buf(buf)
  return buf
end
local buf = fixture()
assert(api.format())
assert(util.buffer_text(buf) == original:gsub("local x=1", "local x = 1"), "setup defaults were ignored")
buf = fixture()
vim.cmd.VimoiFormat()
assert(
  calls == 2 and util.buffer_text(buf) == original:gsub("local x=1", "local x = 1"),
  "command ignored setup defaults"
)
buf = fixture()
timeout = 91
local opts = { buf = buf, gotmpl = true, host = { timeout_ms = 91 } }
local opts_before = vim.deepcopy(opts)
assert(api.format(opts))
assert(util.buffer_text(buf) == "{{ if true}}\nlocal x = 1\n{{ end}}\n", "partial override lost configured provider")
assert(vim.deep_equal(opts, opts_before), "format mutated call options")
assert(vim.deep_equal(require("vimoi").config.format, configured), "format mutated setup defaults")
buf = fixture()
local before_calls = calls
assert(api.format({ buf = buf, gotmpl = true, host = false }))
assert(calls == before_calls and util.buffer_text(buf) == "{{ if true}}\nlocal x=1\n{{ end}}\n")
assert(api.format({ buf = buf, gotmpl = false, host = false }) == false)
assert(vim.deep_equal(require("vimoi").config.format, configured))
local before = util.buffer_text(buf)
assert(not pcall(api.format, { buf = buf, host = true }))
assert(not pcall(api.format, { buf = buf, range = {} }))
assert(not pcall(api.format, { buf = buf, host = { async = true } }))
assert(not pcall(api.format, { buf = -1 }))
assert(not pcall(api.format, { buf = buf, gotmpl = "yes" }))
assert(not pcall(api.format, { buf = buf, host = { provider = "unsupported" } }))
assert(util.buffer_text(buf) == before and calls == before_calls, "invalid call options produced edits")
print(
  "Formatting configuration: setup defaults, command, per-call deep overrides, disabling and immutable options verified"
)
