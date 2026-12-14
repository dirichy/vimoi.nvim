---@diagnostic disable: duplicate-set-field -- Controlled server responses and selection callbacks.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
  lsp = { references = "select" },
})
local api = vim.api
local actions = require("vimoi.lsp")
local sessions = require("vimoi.render")
local util = require("vimoi.core.util")
local source_map = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
local source = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(source)
local text = "local x=1\nprint(x)\n"
util.set_buffer_text(source, text)
require("vimoi.editor.highlight").configure_template_buffer(source, "lua")
local state = sessions.update(source, assert(await(source_map.trace, text)))
local client = { id = 73, offset_encoding = "utf-8" }
local response, selected, selections = {}, nil, 0
vim.lsp.get_clients = function()
  return { client }
end
vim.lsp.buf_request_all = function(_, _, _, callback)
  callback({ [client.id] = { result = response } })
  return function() end
end
vim.ui.select = function(items, opts, callback)
  selections = selections + 1
  selected = { items = items, opts = opts, callback = callback }
end
local function location(row)
  return {
    uri = vim.uri_from_bufnr(state.buf),
    range = { start = { line = row, character = 6 }, ["end"] = { line = row, character = 7 } },
  }
end
local function reset()
  api.nvim_set_current_buf(source)
  api.nvim_win_set_cursor(0, { 1, 0 })
end
response = { location(0), location(1), location(0) }
reset()
actions.definition()
assert(selections == 1 and #selected.items == 2, "multiple mapped results were not deduplicated/selectable")
assert(selected.items[1].bufnr == source and selected.items[2].bufnr == source)
assert(selected.opts.format_item(selected.items[2]):find("[No Name]:2:7: print(x)", 1, true))
selected.callback(selected.items[2], 2)
assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 2, 6 }))

reset()
actions.definition()
selected.callback(nil, nil)
assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 1, 0 }), "cancelled selection moved cursor")
actions.definition()
api.nvim_win_set_cursor(0, { 1, 1 })
selected.callback(selected.items[2], 2)
assert(vim.deep_equal(api.nvim_win_get_cursor(0), { 1, 1 }), "stale selection moved cursor")

reset()
local before = selections
local list
actions.definition({
  on_list = function(value)
    list = value
  end,
  loclist = true,
})
assert(list and #list.items == 2 and selections == before, "on_list did not take precedence")
actions.definition({ loclist = true })
assert(#vim.fn.getloclist(0) == 2 and selections == before)
vim.cmd.lclose()
reset()
actions.definition({ loclist = false })
assert(#vim.fn.getqflist() == 2 and selections == before)
vim.cmd.cclose()

-- The configured references override merges with default definition behavior.
reset()
actions.references()
assert(selections == before + 1)
response = { location(1) }
reset()
before = selections
actions.definition()
assert(selections == before and vim.deep_equal(api.nvim_win_get_cursor(0), { 2, 6 }))

-- List modes honor configuration even for a single result.
for _, mode in ipairs({ "quickfix", "loclist" }) do
  require("vimoi").config.lsp.definition = mode
  reset()
  actions.definition()
  local items = mode == "quickfix" and vim.fn.getqflist() or vim.fn.getloclist(0)
  assert(#items == 1 and selections == before)
  vim.cmd(mode == "quickfix" and "cclose" or "lclose")
end
print(
  "LSP result UI: mapped choices, deduplication, cancellation/staleness, single jump, setup overrides and per-call precedence"
)
