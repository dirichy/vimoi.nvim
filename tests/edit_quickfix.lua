---@diagnostic disable: duplicate-set-field -- Controlled formatter response; real diff, re-add and quickfix navigation.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local api, actions = vim.api, require("vimoi.api")
local util, sessions = require("vimoi.core.util"), require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local renderer = require("vimoi.render.source_map")
local original = 'banner: short\nkeep: true\nname: {{ "alice" }}\nfixed: true\nnumber: {{ "42" }}\n'
local source, target = api.nvim_create_buf(true, false), api.nvim_create_buf(true, false)
util.set_buffer_text(source, original)
util.set_buffer_text(target, "banner: long\nextra: one\nextra: two\nkeep: true\nname: bob\nfixed: true\nnumber: 43\n")
api.nvim_set_current_buf(source)
actions.diff_buffers(source, target, { filetype = "yaml" })
dofile("tests/helpers/diff.lua")()
local result = assert(actions.get_all())
assert(result.merged == 1 and result.skipped == 2, vim.inspect(result))
assert(vim.bo.buftype == "quickfix", "unresolved edits did not focus quickfix")
local list = vim.fn.getqflist({ items = 0, title = 0, context = 0, id = 0 })
assert(list.title == "Vimoi diff" and #list.items == 2, vim.inspect(list))
assert(list.items[1].bufnr == source and list.items[1].lnum == 5)
assert(list.items[2].lnum == 7, "positions were not adjusted after inserting static lines")
assert(list.items[1].text == result.reasons[1].reason, "quickfix lost the rejection reason")
vim.cmd("cc 1")
assert(api.nvim_get_current_buf() == source and api.nvim_win_get_cursor(0)[1] == 5)
vim.cmd.cnext()
assert(api.nvim_get_current_buf() == source and api.nvim_win_get_cursor(0)[1] == 7)
assert(util.buffer_text(source):find('name: {{ "alice" }}', 1, true))

-- Repeating a wholly rejected re-add still produces navigable entries.
result = assert(actions.get_all())
assert(result.merged == 0 and result.skipped == 2)
assert(vim.bo.buftype == "quickfix" and #vim.fn.getqflist() == 2)
assert(vim.fn.getqflist({ id = 0 }).id ~= list.id, "failed attempt reused a different operation's list")
vim.cmd("cc 1")
local trace = assert(sessions.rebuild(source))
util.set_buffer_text(target, trace.output)
result = assert(actions.get_all())
assert(result.skipped == 0 and #vim.fn.getqflist() == 0, "resolved re-add left stale entries")
assert(vim.fn.getqflist({ winid = 0 }).winid == 0, "resolved list stayed open")

-- Success must preserve a list created by another tool.
vim.fn.setqflist({}, " ", { title = "Other tool", items = { { bufnr = source, lnum = 1, text = "keep me" } } })
assert(actions.get_all().skipped == 0)
assert(vim.fn.getqflist({ title = 0 }).title == "Other tool" and #vim.fn.getqflist() == 1)
require("vimoi.compare").close(assert(require("vimoi.compare").current()))

-- Rejected host formatting preserves source and rebuilds output before retrying.
source = api.nvim_create_buf(true, false)
api.nvim_set_current_buf(source)
util.set_buffer_text(source, original)
require("vimoi.editor.highlight").configure_template_buffer(source, "yaml")
local state = sessions.update(source, assert(await(renderer.trace, original)))
local output = util.buffer_text(state.buf)
local reject = true
package.loaded.conform = {
  format = function(opts, callback)
    if reject then
      util.set_buffer_text(opts.bufnr, output:gsub("alice", "bob"):gsub("42", "43"):gsub("short", "long"))
    end
    callback(nil)
  end,
}
assert(actions.format({ buf = source, gotmpl = false, host = { provider = "conform" } }) == nil)
assert(
  vim.wait(3000, function()
    return sessions.is_current(source, state.map)
  end, 5),
  "rejected formatter output did not rebuild"
)
assert(util.buffer_text(source) == original and util.buffer_text(state.buf) == output, "failed format wrote text")
assert(vim.fn.getqflist({ title = 0 }).title == "Other tool", "atomic format changed quickfix")
assert(actions.format({ buf = source, gotmpl = false, mode = "interactive", host = { provider = "conform" } }))
assert(util.buffer_text(source) == original:gsub("short", "long"))
assert(
  vim.wait(3000, function()
    return sessions.is_current(source, state.map)
  end, 5),
  "partial formatter output did not rebuild"
)
assert(util.buffer_text(state.buf) == output:gsub("short", "long"), "partial format kept rejected output")
list = vim.fn.getqflist({ title = 0, items = 0, context = 0 })
assert(list.title == "Vimoi format" and #list.items == 2, vim.inspect(list))
assert(list.items[1].bufnr == source and list.items[1].lnum == 3 and list.items[2].lnum == 5)
assert(vim.bo.buftype == "quickfix")
vim.cmd("cc 1")
assert(api.nvim_get_current_buf() == source and api.nvim_win_get_cursor(0)[1] == 3)
reject = false
assert(actions.format({ buf = source, gotmpl = false, mode = "interactive", host = { provider = "conform" } }) == false)
assert(#vim.fn.getqflist() == 0)
print(
  "Edit quickfix: partial re-add positions, rejected hunks, native navigation, source recovery, ownership and clearing verified"
)
