---@diagnostic disable: duplicate-set-field -- Controlled server responses and native UI inspection.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  highlight = { mode = "disabled" },
})
local api = vim.api
local actions, sessions = require("vimoi.lsp"), require("vimoi.render")
local host, positions = require("vimoi.editor.host_lsp"), require("vimoi.editor.lsp_position")
local util, source_map = require("vimoi.core.util"), require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local source, state, pending, sent, selected
local client = {
  id = 91,
  name = "test",
  offset_encoding = "utf-16",
  handlers = {},
  server_capabilities = { executeCommandProvider = { commands = { "vimoi.test" } } },
}
function client:supports_method(method)
  return method == "codeAction/resolve" or method == "textDocument/prepareRename"
end
function client:request(method, params, callback, buf)
  assert(buf == state.buf)
  sent = { method = method, params = params, callback = callback }
  return true, 1
end
vim.lsp.get_client_by_id = function(id)
  assert(id == client.id)
  return client
end
vim.lsp.get_clients = function()
  return { client }
end
vim.lsp.buf_request_all = function(buf, method, params, callback)
  assert(buf == state.buf)
  pending = { method = method, params = params(client), callback = callback }
  return function() end
end
vim.ui.select = function(items, _, callback)
  selected = { items = items, callback = callback }
end
local function fixture(text, needle)
  source = api.nvim_create_buf(false, true)
  util.set_buffer_text(source, text)
  api.nvim_set_current_buf(source)
  vim.bo[source].filetype = "gotmpl"
  vim.b[source].vimoi_template_filetype = "lua"
  state = sessions.update(source, assert(await(source_map.trace, text)))
  local first = assert(text:find(needle, 1, true)) - 1
  local row, col = util.byte_to_position(text, first)
  api.nvim_win_set_cursor(0, { row + 1, col })
  api.nvim_buf_call(source, function()
    vim.cmd("let &undolevels = &undolevels")
  end)
  return assert(host.snapshot())
end
local function range(first, last, row)
  return { start = { line = row or 0, character = first }, ["end"] = { line = row or 0, character = last } }
end
local function reply(result)
  pending.callback({ [client.id] = { result = result } })
end
local function settle()
  assert(vim.wait(3000, function()
    return state.map and sessions.is_current(source, state.map)
  end, 5))
end

local request = fixture("{{ if true }}local 名 = math.abs(-1){{ end }}\n", "abs")
assert(host.params(request, client).position.character == #"local 名 = math." - 2)
for _, encoding in ipairs({ "utf-8", "utf-16", "utf-32" }) do
  for _, byte in ipairs({ 0, 6, 9, 12 }) do
    local pos = positions.from_byte(request.map, state.buf, "output", byte, encoding)
    assert(positions.to_byte(request.map, state.buf, "output", pos, encoding) == byte)
  end
end
assert(not positions.to_byte(request.map, state.buf, "output", { line = 0, character = 999 }, "utf-16"))

-- Native mark-indexed range, context fields and client-aware filtering.
local source_column = #"{{ if true }}local "
local action_context = { only = { "quickfix" }, diagnostics = {}, triggerKind = 2 }
actions.code_action({
  range = { start = { 1, source_column }, ["end"] = { 1, source_column } },
  context = action_context,
  filter = function(action, client_id)
    assert(client_id == client.id)
    return action.title == "keep"
  end,
})
assert(pending.params.range.start.character == 6 and pending.params.range["end"].character == 7)
assert(pending.params.context.triggerKind == 2 and #pending.params.context.diagnostics == 0)
assert(action_context.diagnostics and #action_context.diagnostics == 0)
reply({
  { title = "keep", kind = "quickfix" },
  { title = "drop", kind = "quickfix" },
  { title = "other", kind = "refactor" },
})
assert(#selected.items == 1 and selected.items[1].action.title == "keep")
local source_diagnostic = { range = range(source_column, source_column + 1), message = "source diagnostic" }
actions.code_action({ context = { diagnostics = { source_diagnostic } } })
assert(pending.params.context.diagnostics[1].range.start.character == 6)
assert(pending.params.context.diagnostics[1].range["end"].character == 7)
assert(source_diagnostic.range.start.character == source_column, "mutated caller diagnostic")
actions.references({ includeDeclaration = false }, { on_list = function() end })
assert(pending.params.context.includeDeclaration == false)

for _, name in ipairs({ "definition", "declaration", "type_definition", "implementation", "references" }) do
  local list
  local action = name == "references" and function(opts)
    return actions.references(nil, opts)
  end or actions[name]
  action({
    on_list = function(value)
      list = value
    end,
  })
  if name == "references" then
    assert(pending.params.context.includeDeclaration)
  end
  local location = { uri = vim.uri_from_bufnr(state.buf), range = range(6, 7) }
  reply({ location, vim.deepcopy(location) })
  assert(list and #list.items == 1, name .. " did not deduplicate results")
  assert(list.items[1].col == #"{{ if true }}local " + 1, vim.inspect(list))
  list = nil
  action({
    on_list = function(value)
      list = value
    end,
    silent = true,
  })
  api.nvim_win_set_cursor(0, { 1, 0 })
  reply({ location })
  assert(not list, "stale query was displayed")
  api.nvim_win_set_cursor(0, request.cursor)
end

-- Loop results collapse back to one source position; generated output cannot
-- become an exact jump target or highlight range.
request = fixture("{{ range list 1 2 }}local x = {{ . }}\n{{ end }}", "local")
local list
actions.references(nil, {
  on_list = function(value)
    list = value
  end,
})
reply({
  { uri = vim.uri_from_bufnr(state.buf), range = range(6, 7, 0) },
  { uri = vim.uri_from_bufnr(state.buf), range = range(6, 7, 1) },
  { uri = vim.uri_from_bufnr(state.buf), range = range(10, 11, 0) },
})
assert(list and #list.items == 1)
assert(not host.range(request, range(0, 11), "utf-16"))
actions.document_symbol({
  on_list = function(value)
    list = value
  end,
})
reply({ { name = "x", kind = 13, range = range(0, 11), selectionRange = range(6, 7) } })
assert(list.items[1].text == "x")
actions.document_highlight()
reply({ { range = range(6, 7), kind = 3 }, { range = range(10, 11) } })
local reference_ns = api.nvim_get_namespaces()["nvim.lsp.references"]
assert(reference_ns and #api.nvim_buf_get_extmarks(source, reference_ns, 0, -1, {}) == 1)
api.nvim_exec_autocmds("CursorMoved", { buffer = source })
assert(#api.nvim_buf_get_extmarks(source, reference_ns, 0, -1, {}) == 0)

-- LuaLS sees distinct local functions in separate loop executions. A rename
-- of one instance cannot be written into their one shared source definition.
local loop = '{{ range list "one" "two" }}\ndo\n  local label = "{{ . }}"\n'
  .. "  local function double(value)\n    return value * 2\n  end\n"
  .. "  print(label, double(21))\nend\n{{ end }}\n"
request = fixture(loop, "double(21)")
local loop_output = util.buffer_text(state.buf)
local loop_edits = {}
for row, line in ipairs(api.nvim_buf_get_lines(state.buf, 0, -1, false)) do
  local col = line:find("double", 1, true)
  if col then
    loop_edits[#loop_edits + 1] = { range = range(col - 1, col - 1 + #"double", row - 1), newText = "twice" }
    if #loop_edits == 2 then
      break
    end
  end
end
assert(#loop_edits == 2)
local changed, loop_error =
  host.apply_edit(request, { changes = { [vim.uri_from_bufnr(state.buf)] = loop_edits } }, "utf-16")
assert(not changed and loop_error and loop_error:find("repeated template content", 1, true))
assert(util.buffer_text(source) == loop, "rejected loop rename partially changed source")
settle()
assert(util.buffer_text(state.buf) == loop_output, "rejected loop rename left changed rendering")

request = fixture("{{ if true }}local value = 1\nprint(value){{ end }}\n", "value")
local before = util.buffer_text(source)
local edits = { { range = range(6, 11), newText = "renamed" }, { range = range(6, 11, 1), newText = "renamed" } }
actions.code_action({ apply = true })
assert(pending.params.context.triggerKind == 1 and pending.params.range.start.character == 6)
reply({ { title = "Rename", edit = { changes = { [vim.uri_from_bufnr(state.buf)] = edits } } } })
assert(util.buffer_text(source) == "{{ if true }}local renamed = 1\nprint(renamed){{ end }}\n")
settle()
api.nvim_buf_call(source, function()
  vim.cmd.undo()
end)
assert(util.buffer_text(source) == before, "code action was not a single undo")
assert(sessions.rebuild(source))

actions.code_action({ apply = true })
reply({ { title = "Resolve", data = { key = 1 } } })
assert(sent.method == "codeAction/resolve")
sent.callback(nil, { title = "Resolved", edit = { changes = { [vim.uri_from_bufnr(state.buf)] = edits } } })
assert(util.buffer_text(source):find("local renamed", 1, true))
settle()

-- Rename uses prepareRename and edits only one selected server's result.
request = fixture("{{ if true }}local value = 1\nprint(value){{ end }}\n", "value")
local previous_request = sent
actions.rename("renamed", { name = "another-client", silent = true })
assert(sent == previous_request, "rename ignored client name")
actions.rename("renamed", {
  filter = function()
    return false
  end,
  silent = true,
})
assert(sent == previous_request, "rename ignored client filter")
actions.rename("renamed", {
  name = client.name,
  bufnr = source,
  filter = function(candidate)
    return candidate.id == client.id
  end,
})
assert(sent.method == "textDocument/prepareRename")
sent.callback(nil, { range = range(6, 11), placeholder = "value" })
assert(sent.method == "textDocument/rename" and sent.params.newName == "renamed")
sent.callback(nil, { changes = { [vim.uri_from_bufnr(state.buf)] = edits } })
assert(util.buffer_text(source):find("local renamed", 1, true))
settle()

-- Atomic write-back rejects generated edits and restores the rendered buffer.
request = fixture('local value = {{ "generated" }}\n', "value")
before = util.buffer_text(source)
local changed, err = host.apply_edit(request, {
  changes = {
    [vim.uri_from_bufnr(state.buf)] = {
      { range = range(6, 11), newText = "renamed" },
      { range = range(14, 23), newText = "changed" },
    },
  },
}, "utf-16")
assert(changed == nil and err and util.buffer_text(source) == before)
settle()
request = assert(host.snapshot())
changed, err = host.apply_edit(request, { changes = { ["file:///tmp/vimoi-other.lua"] = edits } }, "utf-16")
assert(changed == nil and err and util.buffer_text(source) == before)
changed, err = host.apply_edit(request, {
  changes = {
    [vim.uri_from_bufnr(state.buf)] = {
      { range = range(6, 11), newText = "x" },
      { range = range(8, 12), newText = "y" },
    },
  },
}, "utf-16")
assert(changed == nil and assert(err):find("overlapping", 1, true))

-- Selection crosses template boundaries: reject before issuing a server request.
pending = nil
actions.code_action({ range = { start = { 1, 0 }, ["end"] = { 1, #before - 2 } }, silent = true })
assert(not pending)

request = fixture("local value = math.abs(-1)\n", "-1")
local float_opts = { border = "single" }
actions.signature_help(float_opts)
reply({ signatures = { { label = "abs(x)", parameters = { { label = "x" } } } }, activeParameter = 0 })
local float
for _, win in ipairs(api.nvim_list_wins()) do
  if api.nvim_win_get_config(win).relative ~= "" then
    float = win
  end
end
assert(float and util.buffer_text(api.nvim_win_get_buf(float)):find("abs(x)", 1, true))
assert(api.nvim_win_get_config(float).border[1] == "┌" and float_opts.focus_id == nil)
api.nvim_win_close(float, true)

-- UI selections must revalidate after the user edits the source.
actions.code_action()
reply({ { title = "Rename", edit = { changes = { [vim.uri_from_bufnr(state.buf)] = edits } } } })
assert(selected)
before = util.buffer_text(source) .. "-- edited\n"
util.set_buffer_text(source, before)
selected.callback(selected.items[1])
assert(util.buffer_text(source) == before)

-- Server commands temporarily route applyEdit through source write-back, while
-- retaining an existing handler for unrelated documents and restoring it later.
request = fixture("local value = 1\n", "value")
local fallback_calls = 0
local function fallback(handler_error, params, ctx)
  assert(not handler_error and params.edit and ctx.client_id == client.id)
  fallback_calls = fallback_calls + 1
  return { applied = true }
end
client.handlers["workspace/applyEdit"] = fallback
actions.code_action({ apply = true })
reply({ { title = "Command", command = "vimoi.test", arguments = { "test" } } })
assert(sent.method == "workspace/executeCommand" and sent.params.command == "vimoi.test")
local command_done = sent.callback
local apply = client.handlers["workspace/applyEdit"]
assert(apply ~= fallback)
local response = apply(nil, {
  edit = {
    changes = { [vim.uri_from_bufnr(state.buf)] = {
      { range = range(6, 11), newText = "renamed" },
    } },
  },
}, { client_id = client.id })
assert(response.applied and not response.failureReason and util.buffer_text(source) == "local renamed = 1\n")
apply(nil, { edit = { changes = { ["file:///tmp/other.lua"] = {} } } }, { client_id = client.id })
assert(fallback_calls == 1)
command_done(nil, nil)
assert(client.handlers["workspace/applyEdit"] == fallback)
settle()

request = fixture("local value = 1\n", "value")
host.execute_command(request, client, { title = "Stale command", command = "vimoi.test" }, { silent = true })
command_done = sent.callback
util.set_buffer_text(source, "local changed = 1\n")
response = client.handlers["workspace/applyEdit"](nil, {
  edit = {
    changes = { [vim.uri_from_bufnr(state.buf)] = {
      { range = range(6, 11), newText = "renamed" },
    } },
  },
}, { client_id = client.id })
assert(not response.applied and util.buffer_text(source) == "local changed = 1\n")
command_done(nil, nil)
assert(client.handlers["workspace/applyEdit"] == fallback)
print(
  "Host LSP features: encoded positions, queries, loops, symbols, highlights, signature, resolve, rename, atomic write-back and stale UI verified"
)
