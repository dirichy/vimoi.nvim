---@diagnostic disable: duplicate-set-field -- Capture background notifications.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
})
local api = vim.api
local actions = require("vimoi.lsp")
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local buf = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(buf)
local text = 'local x = {{ "1" }}\n'
require("vimoi.core.util").set_buffer_text(buf, text)
vim.bo[buf].filetype = "gotmpl"
local messages = {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
api.nvim_create_autocmd({ "CursorHold", "CursorHoldI" }, {
  buffer = buf,
  callback = actions.document_highlight,
})
local function idle()
  for _ = 1, 3 do
    for _, event in ipairs({ "CursorHold", "CursorHoldI" }) do
      api.nvim_exec_autocmds(event, { buffer = buf })
    end
  end
  assert(#messages == 0, vim.inspect(messages))
end

-- No render yet, then a current render without a host LSP, then a template tag.
idle()
local state = sessions.update(buf, assert(await(source_map.trace, text)))
assert(#vim.lsp.get_clients({ bufnr = state.buf }) == 0)
idle()
api.nvim_win_set_cursor(0, { 1, #"local x = {{ " })
idle()

-- Explicit actions still explain why they cannot run.
api.nvim_win_set_cursor(0, { 1, 0 })
actions.definition()
assert(#messages == 1 and messages[1]:find("no attached host LSP supports definition", 1, true))
print("Idle document highlights quietly skip missing render, host LSP and cursor mapping")
