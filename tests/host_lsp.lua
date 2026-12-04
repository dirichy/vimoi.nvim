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
  formatter = function(output)
    vim.lsp.buf.format({ bufnr = output, async = false, name = "vimoi-test-lua", timeout_ms = 10000 })
  end,
}))
assert(util.buffer_text(buf) == 'local x = 1\n{{ "-- generated" }}\n')
assert(
  vim.wait(3000, function()
    return sessions.is_current(buf, state.map)
  end, 5),
  "LSP formatter output did not rebuild"
)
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
-- The blink source maps real host candidates back past an inline template tag.
local completion_source = require("vimoi.blink").new()
source = "{{ if true }}local x = math.ab{{ end }}\n"
util.set_buffer_text(buf, source)
state = sessions.update(buf, assert(await(source_map.trace, source)))
local col = assert(source:find("ab", 1, true)) + 1
vim.api.nvim_win_set_cursor(0, { 1, col })
local candidate, requested = nil, false
assert(
  vim.wait(10000, function()
    if not requested then
      requested = true
      completion_source:get_completions({ bufnr = buf, cursor = { 1, col } }, function(response)
        for _, item in ipairs(response.items) do
          if item.label:match("^abs") then
            candidate = item
          end
        end
        requested = false
      end)
    end
    return candidate ~= nil
  end, 100),
  "Lua LSP did not return math.abs completion"
)
assert(candidate.textEdit.range.start.character == col - 2)
local applied = false
completion_source:execute({}, vim.deepcopy(candidate), function() end, function()
  applied = true
  vim.lsp.util.apply_text_edits({ candidate.textEdit }, buf, "utf-8")
end)
assert(applied and util.buffer_text(buf):find("math.abs", 1, true), util.buffer_text(buf))

-- Query and rename through the public source entry using this same client.
source = "{{ if true }}local function greet(value) return value end\nprint(greet(1)){{ end }}\n"
util.set_buffer_text(buf, source)
state = sessions.update(buf, assert(await(source_map.trace, source)))
vim.api.nvim_win_set_cursor(0, { 2, 8 })
local definition, references
local actions = require("vimoi.lsp")
assert(
  vim.wait(10000, function()
    if definition and references then
      return true
    end
    if not definition then
      actions.definition({
        silent = true,
        on_list = function(list)
          definition = list.items
        end,
      })
    end
    if not references then
      actions.references(nil, {
        silent = true,
        on_list = function(list)
          references = list.items
        end,
      })
    end
    return false
  end, 100),
  "Lua LSP did not return mapped definition/references"
)
assert(#definition == 1 and definition[1].lnum == 1 and definition[1].col == #"{{ if true }}local function " + 1)
assert(#references == 2)
actions.rename("welcome")
assert(
  vim.wait(10000, function()
    return util.buffer_text(buf):find("function welcome(value)", 1, true) ~= nil
  end, 10),
  "Lua LSP rename did not write back"
)
assert(
  util.buffer_text(buf) == "{{ if true }}local function welcome(value) return value end\nprint(welcome(1)){{ end }}\n"
)
client:stop(true)
vim.fn.delete(root, "rf")
print(
  "Real Lua LSP: formatting, hover, completion, definition, references and rename through one persistent output client"
)
