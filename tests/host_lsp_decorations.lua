---@diagnostic disable: duplicate-set-field -- Controlled per-client responses.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  highlight = { mode = "disabled" },
})
local api, actions = vim.api, require("vimoi.lsp")
local sessions, util = require("vimoi.render"), require("vimoi.core.util")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local source = api.nvim_create_buf(false, true)
local text = "{{ range list 1 2 }}local 名 = {{ . }}\n{{ end }}"
util.set_buffer_text(source, text)
api.nvim_set_current_buf(source)
require("vimoi.editor.highlight").configure_template_buffer(source, "lua")
local state = sessions.update(source, assert(await(source_map.trace, text)))
local pending, cancellations = {}, 0
local client = {
  id = 71,
  offset_encoding = "utf-16",
  server_capabilities = {
    semanticTokensProvider = {
      legend = { tokenTypes = { "variable" }, tokenModifiers = { "readonly" } },
      full = true,
    },
  },
}
vim.lsp.get_clients = function()
  return { client }
end
vim.lsp.buf_request_all = function(buf, method, params, callback)
  assert(buf == state.buf)
  pending[method] = { params = params(client), callback = callback }
  return function()
    cancellations = cancellations + 1
  end
end
local hint_method, token_method = "textDocument/inlayHint", "textDocument/semanticTokens/full"
actions.inlay_hint.enable(true)
assert(vim.wait(1000, function()
  return pending[hint_method] ~= nil
end))
assert(pending[hint_method].params.range["end"].line == 2)
local function hint(row, character, label)
  return { position = { line = row, character = character }, label = label, paddingLeft = true }
end
pending[hint_method].callback({
  [client.id] = { result = {
    hint(0, 7, ": number"),
    hint(1, 7, ": number"),
    hint(0, 10, "generated"),
  } },
})
local ns = api.nvim_get_namespaces()["vimoi-inlay-hint"]
local marks = api.nvim_buf_get_extmarks(source, ns, 0, -1, { details = true })
assert(#marks == 1, vim.inspect(marks))
assert(marks[1][3] == #"{{ range list 1 2 }}local 名")
assert(marks[1][4].virt_text[1][1] == " : number")

actions.semantic_tokens.enable(true)
assert(pending[token_method])
pending[token_method].callback({
  [client.id] = { result = {
    data = { 0, 6, 1, 0, 1, 1, 6, 1, 0, 1, 0, 4, 1, 0, 0 },
  } },
})
local token_ns = api.nvim_get_namespaces()["vimoi-semantic-tokens"]
marks = api.nvim_buf_get_extmarks(source, token_ns, 0, -1, { details = true })
assert(#marks == 1, vim.inspect(marks))
assert(marks[1][3] == #"{{ range list 1 2 }}local ")
assert(marks[1][4].end_col == #"{{ range list 1 2 }}local 名")
assert(marks[1][4].hl_group == "@lsp.typemod.variable.readonly.lua", vim.inspect(marks))

-- Both features follow a source-only mapping change even when output is equal.
local old_callback = pending[hint_method].callback
text = "{{/* shifted */}}" .. text
util.set_buffer_text(source, text)
sessions.update(source, assert(await(source_map.trace, text)))
assert(vim.wait(1000, function()
  return pending[hint_method].callback ~= old_callback
end))
local latest_callback = pending[hint_method].callback
old_callback({ [client.id] = { result = { hint(0, 7, "stale") } } })
marks = api.nvim_buf_get_extmarks(source, ns, 0, -1, { details = true })
assert(not marks[1][4].virt_text[1][1]:find("stale", 1, true))
latest_callback({ [client.id] = { result = { hint(0, 7, "current") } } })
marks = api.nvim_buf_get_extmarks(source, ns, 0, -1, { details = true })
assert(#marks == 1 and marks[1][4].virt_text[1][1] == " current")
assert(marks[1][3] == #"{{/* shifted */}}{{ range list 1 2 }}local 名")

actions.inlay_hint.enable(false)
assert(#api.nvim_buf_get_extmarks(source, ns, 0, -1, {}) == 0)
latest_callback({ [client.id] = { result = { hint(0, 7, "late") } } })
assert(#api.nvim_buf_get_extmarks(source, ns, 0, -1, {}) == 0)
actions.semantic_tokens.enable(false)
assert(#api.nvim_buf_get_extmarks(source, token_ns, 0, -1, {}) == 0)
assert(cancellations > 0)
api.nvim_buf_delete(source, { force = true })
print(
  "LSP decorations: UTF-16, loops, generated filtering, hint labels, semantic modifiers, source-only refresh, stale results and disable verified"
)
