---@diagnostic disable: duplicate-set-field -- Capture formatter notifications.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local api = vim.api
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local source_map = require("vimoi.render.source_map")
local messages = {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
local function formatter(buf)
  util.set_buffer_text(buf, "draft\n")
  return false
end

local source = api.nvim_create_buf(false, true)
local text = "{{if true}}\nlocal x=1\n{{end}}\n"
util.set_buffer_text(source, text)
local state = sessions.update(source, assert(await(source_map.trace, text)))
require("vimoi.editor.highlight").configure_template_buffer(source, "lua")
assert(require("vimoi.api").format({ buf = source, formatter = formatter }) == nil)
assert(util.buffer_text(source) == text, "cancelled draft or tag edits reached source")
assert(vim.wait(3000, function()
  return sessions.is_current(source, state.map)
end))
assert(util.buffer_text(state.buf) ~= "draft\n", "cancelled draft was not rebuilt")
assert(#messages == 0, vim.inspect(messages))

local ordinary = api.nvim_create_buf(false, true)
util.set_buffer_text(ordinary, "original\n")
assert(require("vimoi.api").format({ buf = ordinary, formatter = formatter }) == nil)
assert(util.buffer_text(ordinary) == "draft\n", "ordinary formatter edits were rolled back")
assert(#messages == 0, vim.inspect(messages))
print("Silent formatter cancellation: no duplicate notification, template drafts discarded, ordinary edits retained")
