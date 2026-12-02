---@diagnostic disable: duplicate-set-field -- Controlled LSP responses; use the real floating preview.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  render = { validate = false },
  highlight = { mode = "injection" },
})
local api, actions = vim.api, require("vimoi.api")
local sessions, util = require("vimoi.render"), require("vimoi.core.util")
local renderer = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local source, state, cursor, pending, request_count
local function fixture(text, needle)
  source = api.nvim_create_buf(false, true)
  util.set_buffer_text(source, text)
  api.nvim_set_current_buf(source)
  require("vimoi.editor.highlight").configure_template_buffer(source, "lua")
  state = sessions.update(source, assert(await(renderer.trace, text)))
  local first = assert(text:find(needle, 1, true)) - 1
  local row, col = util.byte_to_position(text, first)
  cursor = { row + 1, col }
  api.nvim_win_set_cursor(0, cursor)
end
local get_clients, request_all = vim.lsp.get_clients, vim.lsp.buf_request_all
request_count = 0
vim.lsp.get_clients = function(opts)
  assert(opts.bufnr == state.buf and opts.method == "textDocument/hover")
  return { { id = 1 }, { id = 2 } }
end
vim.lsp.buf_request_all = function(buf, method, params, handler)
  assert(buf == state.buf and method == "textDocument/hover")
  request_count = request_count + 1
  pending =
    { handler = handler, utf8 = params({ offset_encoding = "utf-8" }), utf16 = params({ offset_encoding = "utf-16" }) }
end
local function reply(contents)
  pending.handler({
    [1] = {
      result = {
        contents = contents,
        range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 99 } },
      },
    },
  })
end
local function close_float()
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_get_config(win).relative ~= "" then
      api.nvim_win_close(win, true)
    end
  end
end
fixture("{{ if true }}local 名 = math.abs(-1){{ end }}\n", "abs")
local before, tick = util.buffer_text(source), api.nvim_buf_get_changedtick(source)
actions.hover({ border = "single" })
assert(pending.utf8.textDocument.uri == vim.uri_from_bufnr(state.buf))
assert(pending.utf8.position.line == 0 and pending.utf8.position.character == #"local 名 = math.")
assert(pending.utf16.position.character == #"local 名 = math." - 2)
reply({ kind = "markdown", value = "**abs**\n\nAbsolute value." })
local float
for _, win in ipairs(api.nvim_list_wins()) do
  if api.nvim_win_get_config(win).relative ~= "" then
    float = win
  end
end
assert(float and util.buffer_text(api.nvim_win_get_buf(float)):find("Absolute value.", 1, true))
assert(
  api.nvim_get_current_buf() == source
    and api.nvim_buf_get_changedtick(source) == tick
    and util.buffer_text(source) == before
)
close_float()
actions.hover()
reply({ kind = "plaintext", value = "literal *asterisks*" })
for _, win in ipairs(api.nvim_list_wins()) do
  if api.nvim_win_get_config(win).relative ~= "" then
    assert(vim.bo[api.nvim_win_get_buf(win)].syntax == "plaintext")
  end
end
close_float()
-- Ignore responses after moving, editing source, changing context, or unloading output.
actions.hover()
api.nvim_win_set_cursor(0, { cursor[1], cursor[2] + 1 })
reply("stale cursor")
assert(#api.nvim_list_wins() == 1)
api.nvim_win_set_cursor(0, cursor)
actions.hover()
util.set_buffer_text(source, before .. "-- newer\n")
reply("stale source")
assert(#api.nvim_list_wins() == 1)
fixture("{{ if true }}local 名 = math.abs(-1){{ end }}\n", "abs")
actions.hover()
api.nvim_buf_delete(state.buf, { force = true })
reply("unloaded output")
assert(#api.nvim_list_wins() == 1)
-- Tags and unexecuted branches never send host queries.
for _, case in ipairs({
  { '{{ "generated" }}\n', "generated" },
  { "{{ if false }}local hidden = 1{{ end }}\n", "hidden" },
}) do
  fixture(case[1], case[2])
  local count = request_count
  actions.hover({ silent = true })
  assert(request_count == count)
  close_float()
end
fixture("{{ range list 1 2 }}local value = math.abs(-1)\n{{ end }}", "abs")
actions.hover()
assert(pending.utf16.position.line == 0, "loop hover did not use the first execution")
-- Aggregate multiple clients in stable order.
pending.handler({ [2] = { result = { contents = "second" } }, [1] = { result = { contents = "first" } } })
for _, win in ipairs(api.nvim_list_wins()) do
  if api.nvim_win_get_config(win).relative ~= "" then
    local text = util.buffer_text(api.nvim_win_get_buf(win))
    assert(text:find("first", 1, true) < text:find("second", 1, true), text)
  end
end
close_float()
-- Tag previews need no host client and are exact even between empty sentinels.
vim.lsp.get_clients = function()
  error("tag preview unexpectedly looked up a host client")
end
for _, case in ipairs({
  { '{{ "first" }}{{ "second" }}\n', "first", "first" },
  { '{{ "first" }}{{ "second" }}\n', "second", "second" },
  { '{{ "first" }}{{ "second" }}\n', '{{ "second', "second" },
  { 'before \n{{- "first" -}} \n{{ "second" }}\n', '"first"', "first" },
  { '{{ range list "first" "second" }}{{ . }}{{ end }}', "{{ . }}", "first" },
  { '{{ printf "one\\ntwo\\n" }}', "printf", "one\ntwo" },
  { '{{ "*literal*" }}', "literal", "*literal*" },
  { '{{ define "inner" }}inside{{ end }}{{ template "inner" . }}', "{{ template", "inside" },
}) do
  fixture(case[1], case[2])
  local original, source_tick = util.buffer_text(source), api.nvim_buf_get_changedtick(source)
  actions.hover()
  local preview
  for _, win in ipairs(api.nvim_list_wins()) do
    if api.nvim_win_get_config(win).relative ~= "" then
      assert(not preview, "multiple preview floats")
      preview = win
    end
  end
  assert(preview, "no preview for " .. case[1])
  local config = api.nvim_win_get_config(preview)
  assert(config.title[1][1] == " Rendered preview " and config.title_pos == "center")
  assert(config.border[1] == "╭", "tag preview did not get a rounded border")
  local preview_buf = api.nvim_win_get_buf(preview)
  assert(table.concat(api.nvim_buf_get_lines(preview_buf, 0, -1, false), "\n") == case[3])
  assert(vim.bo[preview_buf].syntax == "lua", "tag preview did not use host syntax")
  assert(api.nvim_get_current_buf() == source and api.nvim_buf_get_changedtick(source) == source_tick)
  assert(util.buffer_text(source) == original)
  close_float()
end
actions.hover({ border = "single", title = "Custom preview", title_pos = "left" })
for _, win in ipairs(api.nvim_list_wins()) do
  local config = api.nvim_win_get_config(win)
  if config.relative ~= "" then
    assert(config.title[1][1] == "Custom preview" and config.title_pos == "left")
    assert(config.border[1] == "┌", "custom border was overwritten")
  end
end
close_float()
-- Empty/control tags and inactive text must not borrow output from other tags.
for _, case in ipairs({
  { '{{ "" }}{{ "visible" }}', '{{ ""' },
  { '{{ if false }}{{ "hidden" }}{{ else }}{{ "visible" }}{{ end }}', '"hidden"' },
  { '{{ if false }}hidden{{ else }}{{ "visible" }}{{ end }}', "hidden" },
  { '{{ $value := "hidden" }}{{ "visible" }}', "$value" },
  { '{{/* comment */}}{{ "visible" }}', "comment" },
  { '{{ if true }}{{ "visible" }}{{ end }}', "if true" },
  { "{{ range list 1 2 }}{{ . }}{{ end }}", "range list" },
}) do
  fixture(case[1], case[2])
  actions.hover({ silent = true })
  assert(#api.nvim_list_wins() == 1, "unexecuted or empty tag previewed unrelated output")
end
vim.lsp.get_clients, vim.lsp.buf_request_all = get_clients, request_all
print(
  "Host hover: UTF encodings, native float, plaintext, stale responses, static scope, first loop execution and multiple clients verified"
)
