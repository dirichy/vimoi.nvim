-- A fenced gotmpl parser can run without any gotmpl FileType event or vimoi setup.
vim.cmd("filetype plugin on")
vim.cmd("syntax on")
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/source", "p")
local lines = {
  "# Template examples",
  "",
  "**Name:** {{ .name }}",
  "",
  "```gotmpl",
  "{{ if true }}",
  "hello {{ .name }}",
  "{{ end }}",
  "```",
  "",
  "```lua",
  "local value = 1",
  "```",
}
local plain = root .. "/examples.md"
vim.fn.writefile(lines, plain)
local parsed_on_filetype = 0
vim.api.nvim_create_autocmd("FileType", {
  pattern = "markdown",
  callback = function(args)
    vim.treesitter.start(args.buf, "markdown")
    assert(vim.treesitter.get_parser(args.buf, "markdown")):parse(true)
    parsed_on_filetype = parsed_on_filetype + 1
  end,
})
vim.cmd.edit(vim.fn.fnameescape(plain))
assert(parsed_on_filetype == 1 and vim.v.errmsg == "", vim.v.errmsg)
local markdown = assert(vim.treesitter.get_parser(0, "markdown"))
markdown:parse(true)
local fenced = assert(markdown:children().gotmpl, "fenced gotmpl was not injected")
assert(not fenced:children().markdown, "plain Markdown assigned a template host language to the gotmpl fence")
assert(markdown:children().lua, "other fenced languages stopped injecting")
assert(markdown:children().markdown_inline, "inline Markdown was not injected")
assert(not package.loaded["vimoi.editor.highlight"], "ordinary Markdown initialized template highlighting")
assert(not package.loaded["vimoi.render"], "ordinary Markdown initialized rendering")
assert(not package.loaded.vimoi, "ordinary Markdown eagerly loaded plugin configuration")
-- Managed Markdown templates must also support gotmpl -> Markdown -> fenced Lua.
dofile("tests/helpers/setup.lua")({
  chezmoi_source_dir = root .. "/source",
  diagnostics = { enabled = false },
  highlight = { mode = "injection" },
})
local source = root .. "/source/examples.md.tmpl"
vim.fn.writefile(lines, source)
vim.cmd.edit(vim.fn.fnameescape(source))
local buf = vim.api.nvim_get_current_buf()
assert(vim.wait(2000, function()
  return vim.b[buf].vimoi_template_configured == true
end, 10))
assert(vim.bo[buf].filetype == "gotmpl" and vim.b[buf].vimoi_template_language == "markdown")
local parser = assert(vim.treesitter.get_parser(buf, "gotmpl"))
parser:parse(true)
local host = assert(parser:children().markdown, "template Markdown injection is missing")
assert(host:children().lua, "nested fenced Lua injection is missing")
assert(host:children().markdown_inline, "nested inline Markdown injection is missing")
assert(vim.v.errmsg == "", vim.v.errmsg)
assert(not package.loaded["vimoi.render"], "injection-only highlighting loaded rendered state")
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(root, "rf")
print(
  "Markdown injection: first-open fenced gotmpl before setup, inline Markdown, Lua fences and managed Markdown templates verified"
)
