local function example(path)
  local help = table.concat(vim.fn.readfile(path), "\n")
  local first = assert(help:find("*vimoi-lsp-override*", 1, true))
  return assert(help:sub(first):match(">lua\n(.-)\n<"))
end
local code = example("doc/vimoi.txt")
assert(code == example("doc/vimoi.cnx"), "override examples differ between languages")

local native_calls, projected_calls = 0, 0
---@type { name?: string, args?: table, count?: integer, opts?: table, argument?: string|table }
local received = {}
local names = {
  "hover",
  "definition",
  "declaration",
  "type_definition",
  "implementation",
  "references",
  "rename",
  "code_action",
  "signature_help",
  "document_symbol",
  "document_highlight",
}
for _, name in ipairs(names) do
  vim.lsp.buf[name] = function(...)
    native_calls = native_calls + 1
    received = { name = name, args = { ... }, count = select("#", ...) }
    return "native"
  end
end
package.loaded["vimoi.editor.lsp"] = {
  request = function(name, opts, argument)
    projected_calls = projected_calls + 1
    received = { name = name, opts = opts, argument = argument }
    return "projected"
  end,
}
package.loaded["vimoi.editor.hover"] = {
  hover = function(opts)
    projected_calls = projected_calls + 1
    received = { name = "hover", opts = opts }
    return "projected"
  end,
}
local captured_definition = vim.lsp.buf.definition
local clear, format, hints = vim.lsp.buf.clear_references, vim.lsp.buf.format, vim.lsp.inlay_hint
assert(loadstring(code))()
assert(vim.lsp.buf.clear_references == clear and vim.lsp.buf.format == format and vim.lsp.inlay_hint == hints)

local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(source)
vim.bo.filetype = "lua"
for _, name in ipairs(names) do
  assert(vim.lsp.buf[name]() == "native", "ordinary call did not reach native " .. name)
  assert(received.name == name and received.count == 0)
end
assert(native_calls == #names and projected_calls == 0)

vim.bo.filetype = "gotmpl"
for _, name in ipairs(names) do
  assert(vim.lsp.buf[name]() == "projected", "template call did not reach Vimoi " .. name)
  assert(received.name == name)
end
assert(native_calls == #names and projected_calls == #names)
local context, opts = { includeDeclaration = false }, { loclist = true }
vim.lsp.buf.references(context, opts)
assert(received.argument == context and received.opts == opts)
local rename_opts = { bufnr = source, name = "lua_ls" }
vim.lsp.buf.rename("new_name", rename_opts)
assert(received.argument == "new_name" and received.opts == rename_opts)
local action_opts = { context = { only = { "quickfix" } }, apply = true }
vim.lsp.buf.code_action(action_opts)
assert(received.opts == action_opts)

-- Already captured references retain their original function, as documented.
assert(captured_definition() == "native")

-- rename(bufnr=...) follows the target buffer even when another buffer is current.
local ordinary = vim.api.nvim_create_buf(false, true)
vim.bo[ordinary].filetype = "lua"
assert(vim.lsp.buf.rename("native_name", { bufnr = ordinary }) == "native")
vim.api.nvim_set_current_buf(ordinary)
assert(vim.lsp.buf.rename("template_name", rename_opts) == "projected")
assert(received.argument == "template_name" and received.opts == rename_opts)
print(
  "Documented LSP override: both languages, native fallback without recursion, template routing, arguments, target buffer and captured references verified"
)
