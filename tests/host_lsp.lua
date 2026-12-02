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
-- The same persistent output client serves source-position hover.
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_win_set_cursor(0, { 1, 6 })
require("vimoi.api").hover({ silent = true })
local hover_win
assert(
  vim.wait(10000, function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        local documentation = util.buffer_text(vim.api.nvim_win_get_buf(win))
        if documentation:find("x", 1, true) and documentation:find("integer", 1, true) then
          hover_win = win
          return true
        end
        -- LuaLS can answer "Workspace loading" before its first analysis completes.
        assert(documentation:find("Workspace loading", 1, true), documentation)
        vim.api.nvim_win_close(win, true)
        require("vimoi.api").hover({ silent = true })
      end
    end
    return false
  end, 100),
  "Lua LSP did not return variable hover documentation"
)
vim.api.nvim_win_close(assert(hover_win), true)
client:stop(true)
vim.fn.delete(root, "rf")
print("Real Lua LSP: rendered formatting and source-position hover with native client attachment retained")
