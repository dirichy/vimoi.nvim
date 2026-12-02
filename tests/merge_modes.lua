---@diagnostic disable: duplicate-set-field -- Controlled choices and formatter output; real shared merge engine.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local api, actions = vim.api, require("vimoi.api")
local util, sessions = require("vimoi.core.util"), require("vimoi.render")
local renderer, await = require("vimoi.render.source_map"), dofile("tests/helpers/await.lua")
local original = 'left=old; name={{ "alice" }}\nkeep=true\n{{ if true }}\ninside=true\n{{ end }}\ntail=true\n'
local trace = assert(await(renderer.trace, original))
local target_text =
  trace.output:gsub("left=old", "left=new"):gsub("alice", "bob"):gsub("inside=true\n", "inside=true\nadded=true\n")
local source, target, state, view
local choices = 0
local function settle()
  assert(
    vim.wait(3000, function()
      return sessions.is_current(source, state.map)
    end, 5),
    "formatted output did not rebuild"
  )
end
vim.fn.getchar = function()
  choices = choices + 1
  return string.byte("a")
end
local function fixture(diff)
  vim.cmd.cclose()
  local current = require("vimoi.compare").current()
  if current then
    require("vimoi.compare").close(current)
  end
  source = api.nvim_create_buf(true, false)
  api.nvim_set_current_buf(source)
  util.set_buffer_text(source, original)
  require("vimoi.editor.highlight").configure_template_buffer(source, "yaml")
  state = sessions.update(source, assert(await(renderer.trace, original)))
  if diff then
    target = api.nvim_create_buf(true, false)
    util.set_buffer_text(target, target_text)
    actions.diff_buffers(source, target, { filetype = "yaml" })
    dofile("tests/helpers/diff.lua")()
    view = assert(require("vimoi.compare").current())
  end
  vim.fn.setqflist({}, " ", { title = "Existing", items = {} })
  choices = 0
end
assert(require("vimoi").config.readd.mode == "interactive")
assert(require("vimoi").config.format.mode == "atomic")
for _, mode in ipairs({ "atomic", "partial", "interactive" }) do
  fixture(true)
  local opts = { mode = mode }
  local result = actions.readd(nil, opts)
  assert(opts.mode == mode)
  if mode == "atomic" then
    assert(result == nil and choices == 0 and util.buffer_text(source) == original)
    assert(vim.fn.getqflist({ title = 0 }).title == "Existing")
  else
    assert(result and result.merged > 0 and result.skipped > 0)
    local text = util.buffer_text(source)
    assert(text:find("left=new", 1, true) and text:find('{{ "alice" }}', 1, true))
    assert((text:find("added=true", 1, true) ~= nil) == (mode == "interactive"))
    assert(choices == (mode == "interactive" and 1 or 0))
    assert((vim.bo.buftype == "quickfix") == (mode == "interactive"))
  end
end

-- A single hunk contains both a safe static edit and a generated edit.
for _, mode in ipairs({ "atomic", "partial", "interactive" }) do
  fixture(true)
  api.nvim_set_current_win(view.target_win)
  api.nvim_win_set_cursor(0, { 1, 0 })
  local result = actions.put_hunk({ mode = mode })
  assert(choices == 0)
  if mode == "atomic" then
    assert(not result and util.buffer_text(source) == original)
  else
    assert(result and util.buffer_text(source):find("left=new", 1, true))
    assert(util.buffer_text(source):find('{{ "alice" }}', 1, true))
    assert((vim.bo.buftype == "quickfix") == (mode == "interactive"))
  end
end

-- A single-hunk choice has the same three policies.
for _, mode in ipairs({ "atomic", "partial", "interactive" }) do
  fixture(true)
  api.nvim_set_current_win(view.target_win)
  local row = assert(util.buffer_text(target):find("added=true", 1, true)) - 1
  row = util.byte_to_position(util.buffer_text(target), row)
  api.nvim_win_set_cursor(0, { row + 1, 0 })
  local result = actions.put_hunk({ mode = mode })
  assert(choices == (mode == "interactive" and 1 or 0))
  assert((util.buffer_text(source):find("added=true", 1, true) ~= nil) == (mode == "interactive"))
  assert((not not result) == (mode == "interactive"))
  if mode ~= "interactive" then
    assert(vim.fn.getqflist({ title = 0 }).title == "Existing")
  end
end

package.loaded.conform = {
  format = function(opts, done)
    util.set_buffer_text(opts.bufnr, target_text)
    done(nil)
  end,
}
for _, mode in ipairs({ "atomic", "partial", "interactive" }) do
  fixture(false)
  local result = actions.format({ buf = source, mode = mode, gotmpl = false, host = { provider = "conform" } })
  assert(state.map == nil)
  settle()
  if mode == "atomic" then
    assert(result == nil and choices == 0)
    assert(util.buffer_text(source) == original and util.buffer_text(state.buf) == trace.output)
  else
    assert(result and util.buffer_text(source):find("left=new", 1, true))
    assert(util.buffer_text(source):find('{{ "alice" }}', 1, true))
    assert(not util.buffer_text(state.buf):find("bob", 1, true), "rejected draft output was kept")
    assert((util.buffer_text(source):find("added=true", 1, true) ~= nil) == (mode == "interactive"))
    assert(choices == (mode == "interactive" and 1 or 0))
    assert((vim.bo.buftype == "quickfix") == (mode == "interactive"))
    assert(sessions.is_current(source, state.map))
  end
  assert(state.editing == nil and vim.bo[state.buf].readonly and not vim.bo[state.buf].modifiable)
end

-- A modal selection keeps the formatter transaction protected until input returns.
fixture(false)
vim.fn.getchar = function()
  assert(state.editing and util.buffer_text(source) == original)
  return string.byte("a")
end
assert(actions.format({ buf = source, mode = "interactive", gotmpl = false, host = { provider = "conform" } }))
assert(state.editing == nil)
assert(util.buffer_text(source):find("added=true", 1, true))
settle()
assert(sessions.is_current(source, state.map) and not vim.bo[state.buf].modifiable)

-- Setup values are defaults; per-call modes override without mutation.
fixture(false)
require("vimoi").config.format.mode = "partial"
assert(not actions.format({ buf = source, mode = "atomic", gotmpl = false, host = { provider = "conform" } }))
assert(util.buffer_text(source) == original and require("vimoi").config.format.mode == "partial")
settle()
assert(actions.format({ buf = source, gotmpl = false, host = { provider = "conform" } }))
fixture(true)
require("vimoi").config.readd.mode = "partial"
assert(not actions.readd(nil, { mode = "atomic" }))
assert(util.buffer_text(source) == original and require("vimoi").config.readd.mode == "partial")
assert(actions.readd().merged > 0)
-- Atomic rejection reports once with a count and reason; successful format is quiet.
fixture(false)
local notify, messages = vim.notify, {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
assert(not actions.format({ buf = source, mode = "atomic", gotmpl = false, host = { provider = "conform" } }))
assert(#messages == 1 and messages[1]:find("source unchanged", 1, true), vim.inspect(messages))
assert(messages[1]:find("2 edits cannot be merged", 1, true), messages[1])
assert(util.buffer_text(source) == original)
fixture(false)
messages = {}
package.loaded.conform.format = function(opts, done)
  util.set_buffer_text(opts.bufnr, trace.output:gsub("left=old", "left=new"))
  done(nil)
end
assert(actions.format({ buf = source, mode = "atomic", gotmpl = false, host = { provider = "conform" } }))
assert(#messages == 0, "successful formatting produced a notification")
vim.notify = notify
print("Shared merge modes: re-add, single hunks, formatter drafts, modal choices and configuration overrides verified")
