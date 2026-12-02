---@diagnostic disable: duplicate-set-field -- Real blink acceptance with controlled LSP items.
local path = vim.env.VIMOI_TEST_BLINK or vim.env.VIMOI_DEMO_BLINK
if not path then
  print("SKIP host blink integration: set VIMOI_TEST_BLINK")
  return
end
vim.opt.runtimepath:append(path)
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  highlight = { mode = "injection" },
})
local cmp = require("blink.cmp")
cmp.setup({
  fuzzy = { implementation = "lua", frecency = { enabled = false } },
  completion = {
    accept = { auto_brackets = { enabled = false }, dot_repeat = false },
    documentation = { auto_show = false },
  },
  sources = { default = { "vimoi" }, providers = { vimoi = { module = "vimoi.blink" } } },
  cmdline = { enabled = false },
  signature = { enabled = false },
})
local api, util = vim.api, require("vimoi.core.util")
local sessions, renderer = require("vimoi.render"), require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local buf = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(buf)
require("vimoi.editor.highlight").configure_template_buffer(buf, "lua")
local text = "{{ if true }}math.ab{{ end }}\n"
util.set_buffer_text(buf, text)
local state = sessions.update(buf, assert(await(renderer.trace, text)))
api.nvim_win_set_cursor(0, { 1, 20 })
local client = {
  id = 7,
  offset_encoding = "utf-16",
  server_capabilities = { completionProvider = { triggerCharacters = { ".", ":" } } },
}
function client:supports_method()
  return false
end
vim.lsp.get_clients = function()
  return { client }
end
vim.lsp.get_client_by_id = function()
  return client
end
local new_text, format = "abs", 1
vim.lsp.buf_request_all = function(output, method, params, callback)
  assert(output == state.buf and method == "textDocument/completion")
  assert(params(client).context.triggerKind == 1)
  callback({
    [client.id] = {
      result = {
        {
          label = "abs",
          insertTextFormat = format,
          textEdit = {
            newText = new_text,
            range = { start = { line = 0, character = 5 }, ["end"] = { line = 0, character = 7 } },
          },
        },
      },
    },
  })
  return function() end
end
local sources = require("blink.cmp.sources.lib")
local provider = sources.get_provider_by_id("vimoi")
assert(vim.tbl_contains(provider:get_trigger_characters(), ":"))
local function accept(id)
  local ctx = require("blink.cmp.completion.trigger.context").new({
    id = id,
    providers = { "vimoi" },
    initial_trigger_kind = "manual",
    trigger_kind = "manual",
  })
  local candidate
  provider:get_completions(ctx, function(items)
    for _, item in ipairs(items) do
      if item._vimoi_host then
        candidate = item
      end
    end
  end)
  assert(candidate)
  local done = false
  require("blink.cmp.completion.accept")(ctx, candidate, function()
    done = true
  end)
  assert(
    vim.wait(5000, function()
      return done
    end, 10),
    "blink acceptance did not complete"
  )
end
accept(1)
assert(util.buffer_text(buf) == "{{ if true }}math.abs{{ end }}\n", util.buffer_text(buf))
vim.cmd.undo()
assert(util.buffer_text(buf) == text, "completion undo did not restore source")
vim.cmd.redo()
assert(util.buffer_text(buf) == "{{ if true }}math.abs{{ end }}\n")
-- Acceptance goes through blink's actual snippet expansion and retains tabstops.
util.set_buffer_text(buf, text)
assert(sessions.rebuild(buf))
api.nvim_win_set_cursor(0, { 1, 20 })
new_text, format = "abs(${1:value})$0", 2
accept(2)
assert(util.buffer_text(buf) == "{{ if true }}math.abs(value){{ end }}\n", util.buffer_text(buf))
assert(vim.snippet.active(), "snippet tabstops were lost")
vim.snippet.stop()
-- execute supplies the escaped edit to blink's real default implementation.
util.set_buffer_text(buf, text)
assert(sessions.rebuild(buf))
api.nvim_win_set_cursor(0, { 1, 20 })
new_text, format = "{{", 1
accept(3)
assert(assert(await(renderer.trace, util.buffer_text(buf))).output == "math.{{\n", util.buffer_text(buf))
