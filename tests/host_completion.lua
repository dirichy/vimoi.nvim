---@diagnostic disable: duplicate-set-field -- Controlled protocol responses; real render maps and source writes.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  highlight = { mode = "injection" },
})
local api, util = vim.api, require("vimoi.core.util")
local sessions, renderer = require("vimoi.render"), require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local source = require("vimoi.blink").new()
local buf, state, cursor, pending, cancelled, resolving, applied
local client = { id = 7, offset_encoding = "utf-16" }
function client:supports_method(method)
  return method == "completionItem/resolve"
end
function client:request(method, item, callback, output)
  assert(method == "completionItem/resolve" and output == state.buf)
  resolving = { item = item, callback = callback }
  return true, 42
end
function client:cancel_request(id)
  assert(id == 42)
  cancelled = true
end
vim.lsp.get_client_by_id = function(id)
  assert(id == client.id)
  return client
end
vim.lsp.get_clients = function(opts)
  assert(opts.bufnr == state.buf and opts.method == "textDocument/completion")
  return { client }
end
vim.lsp.buf_request_all = function(output, method, params, callback)
  assert(output == state.buf and method == "textDocument/completion")
  pending = { params = params(client), callback = callback }
  return function()
    cancelled = true
  end
end
local function fixture(text, needle, occurrence)
  buf = api.nvim_create_buf(false, true)
  util.set_buffer_text(buf, text)
  api.nvim_set_current_buf(buf)
  require("vimoi.editor.highlight").configure_template_buffer(buf, "lua")
  state = sessions.update(buf, assert(await(renderer.trace, text)))
  local start = assert(text:find(needle, occurrence or 1, true)) - 1
  local row, col = util.byte_to_position(text, start + #needle)
  cursor = { row + 1, col }
  -- Normal mode permits the insertion anchor after the final character.
  vim.o.virtualedit = "onemore"
  api.nvim_win_set_cursor(0, cursor)
  pending, applied, cancelled, resolving = nil, false, false, nil
end
local function request(items, defaults)
  local response
  local cancel = source:get_completions({ bufnr = buf, cursor = cursor, trigger = { kind = 1 } }, function(result)
    response = result
  end)
  assert(pending, "host completion was not requested")
  pending.callback({ [client.id] = { result = defaults and { items = items, itemDefaults = defaults } or items } })
  return assert(response).items, cancel
end
local function item(text, first, last)
  return {
    label = text,
    textEdit = {
      newText = text,
      range = { start = { line = 0, character = first }, ["end"] = { line = 0, character = last } },
    },
  }
end
local function execute(candidate)
  local done = false
  candidate = vim.deepcopy(candidate)
  candidate.textEdit.range = candidate.textEdit.range or candidate.textEdit.replace
  candidate.textEdit.insert, candidate.textEdit.replace = nil, nil
  source:execute({}, candidate, function()
    done = true
  end, function(_, accepted)
    applied = true
    local edit = vim.deepcopy(accepted.textEdit)
    edit.range = edit.range or edit.replace
    edit.insert, edit.replace = nil, nil
    vim.lsp.util.apply_text_edits({ edit }, buf, "utf-8")
  end)
  assert(done)
end
fixture("{{ if true }}local 名 = math.ab{{ end }}\n", "math.ab")
local candidates = request({
  item("abs", 15, 17),
  { label = "autoimport", additionalTextEdits = { { newText = "import" } } },
  { label = "command", command = { command = "anything" } },
})
assert(pending.params.position.character == 17, vim.inspect(pending.params))
assert(pending.params.textDocument.uri == vim.uri_from_bufnr(state.buf))
assert(#candidates == 1 and candidates[1].textEdit.range.start.character == 30, vim.inspect(candidates))
execute(candidates[1])
assert(applied and util.buffer_text(buf) == "{{ if true }}local 名 = math.abs{{ end }}\n")

fixture('{{ "prefix" }}math.ab\n', "math.ab")
candidates = request({ item("abs", 11, 13), item("cross-tag", 0, 13) })
assert(#candidates == 1 and candidates[1].label == "abs")

-- A zero-width edit at a static fragment's end belongs to the source cursor's fragment.
fixture("foo{{ if false }}bar{{ end }}baz\n", "foo")
candidates = request({ item("X", 3, 3) })
execute(candidates[1])
assert(util.buffer_text(buf) == "fooX{{ if false }}bar{{ end }}baz\n")
-- A cursor on the right fragment selects that fragment instead.
fixture("foo{{ if false }}bar{{ end }}baz\n", "{{ end }}")
candidates = request({ item("X", 3, 3) })
execute(candidates[1])
assert(util.buffer_text(buf) == "foo{{ if false }}bar{{ end }}Xbaz\n")

fixture("{{ range list 1 2 }}math.ab\n{{ end }}", "math.ab")
candidates = request({ item("abs", 5, 7) })
assert(pending.params.position.line == 0)
execute(candidates[1])
assert(util.buffer_text(buf) == "{{ range list 1 2 }}math.abs\n{{ end }}")
local trace = assert(await(renderer.trace, util.buffer_text(buf)))
assert(trace.output == "math.abs\nmath.abs\n")

-- Reuse re-add's brace escaping, including braces joined across an edit boundary.
fixture("x{a\n", "x{a")
candidates = request({ item("{", 2, 3) })
execute(candidates[1])
assert(assert(await(renderer.trace, util.buffer_text(buf))).output == "x{{\n")
fixture("a{{ if true }}b{{ end }}\n", "a")
candidates = request({ item("{", 1, 1) })
execute(candidates[1])
assert(assert(await(renderer.trace, util.buffer_text(buf))).output == "a{b\n")

-- CompletionList defaults, insert/replace ranges, and multi-line insertion.
fixture("math.ab\n", "math.ab")
local range = { start = { line = 0, character = 5 }, ["end"] = { line = 0, character = 7 } }
candidates = request(
  { { label = "abs", textEditText = "abs\n-- next" } },
  { editRange = { insert = range, replace = range } }
)
execute(candidates[1])
assert(util.buffer_text(buf) == "math.abs\n-- next\n")
fixture("math.ab\n", "math.ab")
candidates = request({ { label = "abs" } })
execute(candidates[1])
assert(util.buffer_text(buf) == "math.abs\n")

-- Listing many snippets never parses them; only the accepted item is inspected.
fixture("math.ab\n", "math.ab")
local snippet = item("abs(${1:value})$0", 5, 7)
snippet.insertTextFormat = 2
local unsafe = item("${1:{{}", 5, 7)
unsafe.insertTextFormat = 2
local grammar = vim.lsp._snippet_grammar
local parse, parses = grammar.parse, 0
grammar.parse = function(text)
  parses = parses + 1
  return parse(text)
end
local many = { snippet, unsafe }
for _ = 1, 100 do
  many[#many + 1] = snippet
end
candidates = request(many)
assert(#candidates == 102 and parses == 0)
local expanded = false
source:execute({}, candidates[1], function() end, function(_, accepted)
  expanded = true
  assert(accepted.textEdit.newText == snippet.textEdit.newText)
end)
assert(expanded and parses == 1)
execute(candidates[2])
assert(not applied and parses == 2, "unsafe snippet reached blink's default implementation")
grammar.parse = parse

-- Resolve can fill documentation, but extra edits/commands cancel acceptance.
fixture("math.ab\n", "math.ab")
candidates = request({ item("abs", 5, 7) })
local resolved
source:resolve(candidates[1], function(result)
  resolved = result
end)
assert(resolving.item.label == "abs")
resolving.callback(nil, { documentation = "docs", additionalTextEdits = { { newText = "import" } } })
assert(resolved.documentation == "docs")
execute(resolved)
assert(not applied and util.buffer_text(buf) == "math.ab\n")

-- Do not apply candidates from an earlier source version or cursor/context.
fixture("math.ab\n", "math.ab")
candidates = request({ item("abs", 5, 7) })
api.nvim_win_set_cursor(0, { 1, 0 })
execute(candidates[1])
assert(not applied)
api.nvim_win_set_cursor(0, cursor)
api.nvim_buf_set_text(buf, 0, 0, 0, 0, { "-- " })
execute(candidates[1])
assert(not applied)
fixture("math.ab\n", "math.ab")
local cancel
candidates, cancel = request({ item("abs", 5, 7) })
cancel()
assert(cancelled)

-- Delayed replies are discarded after typing, even before candidate delivery.
fixture("math.ab\n", "math.ab")
local delayed
source:get_completions({ bufnr = buf, cursor = cursor }, function(result)
  delayed = result
end)
api.nvim_buf_set_text(buf, 0, 7, 0, 7, { "s" })
pending.callback({ [client.id] = { result = { item("abs", 5, 7) } } })
assert(delayed and #delayed.items == 0)

-- Neither dynamic actions nor unexecuted literals issue host requests.
for _, example in ipairs({ { '{{ printf "ab" }}\n', "printf" }, { "{{ if false }}math.ab{{ end }}\n", "math.ab" } }) do
  fixture(example[1], example[2])
  local result
  source:get_completions({ bufnr = buf, cursor = cursor }, function(response)
    result = response
  end)
  assert(result and not pending)
end

fixture("math.ab\n", "math.ab")
require("vimoi").config.completion.host = false
local response
source:get_completions({ bufnr = buf, cursor = cursor }, function(result)
  response = result
end)
assert(response and #response.items == 0 and not pending)
