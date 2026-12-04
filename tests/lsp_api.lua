---@diagnostic disable: duplicate-set-field -- Inspect forwarding to the native entry points.
local lsp = require("vimoi.lsp")
assert(package.loaded["vimoi.editor.lsp"] == nil, "public module eagerly loaded projection machinery")
local received
for _, name in ipairs({
  "definition",
  "declaration",
  "type_definition",
  "implementation",
  "references",
  "document_symbol",
  "document_highlight",
  "clear_references",
  "signature_help",
  "hover",
  "code_action",
  "rename",
}) do
  vim.lsp.buf[name] = function(...)
    received = { name = name, args = { ... }, count = select("#", ...) }
    return "native"
  end
end
local opts = { loclist = true, reuse_win = true }
for _, name in ipairs({ "definition", "declaration", "type_definition", "implementation", "document_symbol" }) do
  assert(lsp[name](opts) == "native")
  assert(received.name == name and received.count == 1 and received.args[1] == opts)
end
local context = { includeDeclaration = false }
assert(lsp.references(context, opts) == "native")
assert(received.count == 2 and received.args[1] == context and received.args[2] == opts)
assert(lsp.references(nil, opts) == "native")
assert(received.count == 2 and received.args[1] == nil and received.args[2] == opts)
local rename_opts = {
  name = "lua_ls",
  filter = function()
    return true
  end,
  bufnr = 0,
}
assert(lsp.rename("new_name", rename_opts) == "native")
assert(received.name == "rename" and received.args[1] == "new_name" and received.args[2] == rename_opts)
assert(lsp.rename(nil, rename_opts) == "native")
assert(received.count == 2 and received.args[1] == nil and received.args[2] == rename_opts)
local action_opts = { context = { only = { "quickfix" }, diagnostics = {} }, apply = true }
assert(lsp.code_action(action_opts) == "native")
assert(received.args[1] == action_opts)
for _, name in ipairs({ "hover", "signature_help" }) do
  local float_opts = { border = "single", focusable = false }
  assert(lsp[name](float_opts) == "native")
  assert(received.name == name and received.args[1] == float_opts)
end
lsp.document_highlight()
assert(received.name == "document_highlight")
lsp.clear_references()
assert(received.name == "clear_references" and received.count == 0)
assert(package.loaded["vimoi.editor.lsp"] == nil, "ordinary file loaded template machinery")
assert(not pcall(lsp.rename, {}), "rename accepted a non-string new name")
assert(not pcall(lsp.references, "invalid"), "references accepted a non-table context")
print(
  "LSP public API: native argument order, options, nil arguments, return values and lazy ordinary-buffer forwarding verified"
)
