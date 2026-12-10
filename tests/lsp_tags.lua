dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
})
local api = vim.api
local lsp = require("vimoi.lsp")
local in_tag = require("vimoi.parser").in_tag
for _, text in ipairs({
  "{{ $name }}",
  '{{- printf "%s}}" $name -}}',
  "{{ printf `{{ fake }}` $name }}",
  "{{/* $name {{ fake }} */}}",
  "{{\n $name\n}}",
  "{{ $name",
  '{{ printf "unfinished $name',
}) do
  local source = "prefix " .. text
  local byte = assert(source:find("$name", 1, true)) - 1
  assert(in_tag(source, byte), source)
  assert(not in_tag(source, 0), source)
end
local text = '{{ define "x" }}body{{ $name }}{{ end }} suffix'
assert(not in_tag(text, assert(text:find("body", 1, true)) - 1))
assert(not in_tag(text, #text - 1))
assert(in_tag("{{x}}", 0) and in_tag("{{x}}", 4) and not in_tag("{{x}}", 5))

local host_calls = 0
package.loaded["vimoi.editor.lsp"] = {
  request = function()
    host_calls = host_calls + 1
  end,
}
local source = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(source)
api.nvim_buf_set_lines(source, 0, -1, false, {
  '{{ $name := "one" }}',
  'local value = {{ printf "%s" $name }}',
})
vim.bo[source].filetype = "gotmpl"
local function cursor()
  api.nvim_win_set_cursor(0, { 2, #'local value = {{ printf "%s" $' })
end

-- Compare with Neovim's actual gd/gD; mappings must not recursively invoke themselves.
for _, action in ipairs({ { "gd", lsp.definition }, { "gD", lsp.declaration } }) do
  cursor()
  vim.cmd.normal({ args = { action[1] }, bang = true })
  local expected = api.nvim_win_get_cursor(0)
  assert(expected[1] == 1)
  local calls = 0
  vim.keymap.set("n", action[1], function()
    calls = calls + 1
    action[2]()
  end, { buffer = source })
  cursor()
  vim.cmd.normal({ args = { action[1] } })
  assert(calls == 1 and vim.deep_equal(api.nvim_win_get_cursor(0), expected))
end
assert(host_calls == 0)

cursor()
local before = api.nvim_buf_get_lines(source, 0, -1, false)
for _, name in ipairs({ "type_definition", "implementation", "signature_help", "document_highlight", "code_action" }) do
  lsp[name]()
end
lsp.references()
lsp.rename("changed")
assert(host_calls == 0, "tag action queried rendered output")
assert(vim.deep_equal(before, api.nvim_buf_get_lines(source, 0, -1, false)))

-- Whole-document queries and static host positions retain projection.
lsp.document_symbol()
assert(host_calls == 1)
api.nvim_win_set_cursor(0, { 2, 6 })
lsp.definition()
assert(host_calls == 2)

-- The documented optional native wrapper must still reach gd without recursion.
local help = table.concat(vim.fn.readfile("doc/vimoi.txt"), "\n")
local first = assert(help:find("*vimoi-lsp-override*", 1, true))
assert(loadstring(assert(help:sub(first):match(">lua\n(.-)\n<"))))()
cursor()
vim.lsp.buf.definition()
assert(api.nvim_win_get_cursor(0)[1] == 1 and host_calls == 2)
print(
  "Tag LSP actions: native gd/gD, no rendered queries, unrenderable tags, delimiters, quoted braces and optional override"
)
