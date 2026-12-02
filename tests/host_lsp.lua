if vim.fn.executable("lua-language-server") == 0 then
  print("SKIP real host LSP integration: install lua-language-server to run this test")
  return
end
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local source_map = require("vimoi.render.source_map")
local buf = vim.api.nvim_create_buf(false, true)
local source = 'local x=1\n{{ "-- generated" }}\n'
util.set_buffer_text(buf, source)
local state = sessions.update(buf, assert(await(source_map.trace, source)))
vim.bo[buf].filetype = "gotmpl"
vim.bo[state.buf].buftype, vim.bo[state.buf].filetype = "", "lua"
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local id = assert(vim.lsp.start({
  name = "vimoi-test-lua",
  cmd = { "lua-language-server", "--logpath=" .. root .. "/logs", "--metapath=" .. root .. "/meta" },
  root_dir = root,
  settings = { Lua = { format = { enable = true }, workspace = { checkThirdParty = false } } },
}, { bufnr = state.buf }))
local client = assert(vim.lsp.get_client_by_id(id))
assert(
  vim.wait(10000, function()
    return client.initialized
  end, 10),
  "Lua LSP did not initialize"
)
assert(require("vimoi.api").format({
  buf = buf,
  gotmpl = false,
  host = { provider = "lsp", name = "vimoi-test-lua", timeout_ms = 10000 },
}))
assert(util.buffer_text(buf) == 'local x = 1\n{{ "-- generated" }}\n')
assert(util.buffer_text(state.buf) == "local x = 1\n-- generated\n")
assert(sessions.is_current(buf, state.map))
client:stop(true)
vim.fn.delete(root, "rf")
print("Real Lua LSP: rendered formatting projected to static source with native client attachment retained")
