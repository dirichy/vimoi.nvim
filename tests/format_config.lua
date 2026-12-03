local util = require("vimoi.core.util")
local calls = 0
local function format_host(buf)
  calls = calls + 1
  util.set_buffer_text(buf, util.buffer_text(buf):gsub("local x=1", "local x = 1"))
end
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  format = { gotmpl = false, formatter = format_host },
})
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local api = require("vimoi.api")
local configured = vim.deepcopy(require("vimoi").config.format)
local original = "{{if true}}\nlocal x=1\n{{end}}\n"
local function fixture()
  local buf = vim.api.nvim_create_buf(false, true)
  util.set_buffer_text(buf, original)
  local state = sessions.update(buf, assert(await(source_map.trace, original)))
  require("vimoi.editor.highlight").configure_template_buffer(buf, "lua")
  vim.api.nvim_set_current_buf(buf)
  return buf
end
local buf = fixture()
assert(api.format())
assert(util.buffer_text(buf) == original:gsub("local x=1", "local x = 1"), "setup defaults were ignored")
buf = fixture()
vim.cmd.VimoiFormat()
assert(calls == 2 and util.buffer_text(buf) == original:gsub("local x=1", "local x = 1"))
buf = fixture()
assert(api.format({ buf = buf, gotmpl = true }))
assert(util.buffer_text(buf) == "{{ if true}}\nlocal x = 1\n{{ end}}\n", "override lost configured callback")
buf = fixture()
local opts = {
  buf = buf,
  gotmpl = true,
  formatter = function(output)
    util.set_buffer_text(output, util.buffer_text(output):gsub("local x=1", "local x = 2"))
  end,
}
local before_calls, opts_before = calls, vim.deepcopy(opts)
assert(api.format(opts))
assert(util.buffer_text(buf) == "{{ if true}}\nlocal x = 2\n{{ end}}\n")
assert(calls == before_calls, "per-call callback did not replace the default")
assert(vim.deep_equal(opts, opts_before) and vim.deep_equal(require("vimoi").config.format, configured))
buf = fixture()
assert(api.format({ buf = buf, gotmpl = true, formatter = false }))
assert(calls == before_calls and util.buffer_text(buf) == "{{ if true}}\nlocal x=1\n{{ end}}\n")
assert(api.format({ buf = buf, gotmpl = false, formatter = false }) == false)
local before = util.buffer_text(buf)
assert(not pcall(api.format, { buf = buf, formatter = true }))
assert(not pcall(api.format, { buf = buf, range = {} }))
assert(not pcall(api.format, { buf = -1 }))
assert(not pcall(api.format, { buf = buf, gotmpl = "yes" }))
assert(not pcall(api.format, { buf = buf, formatter = { provider = "conform" } }))
assert(util.buffer_text(buf) == before and calls == before_calls)
print("Format configuration: callback defaults, command, per-call replacement, disabling and immutability verified")
