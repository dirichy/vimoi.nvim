---@diagnostic disable: duplicate-set-field -- Observe native buffer notifications and controlled LSP responses.
dofile("tests/helpers/setup.lua")({
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
})
local await = dofile("tests/helpers/await.lua")
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local util = require("vimoi.core.util")
local cli = require("vimoi.core.cli")
local execute, renders = cli.execute_template, 0
cli.execute_template = function(...)
  renders = renders + 1
  return execute(...)
end

local function fixture(text)
  local buf = vim.api.nvim_create_buf(false, true)
  util.set_buffer_text(buf, text)
  local trace = assert(await(source_map.trace, text))
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("let &undolevels = &undolevels")
  end)
  local state = sessions.update(buf, trace)
  return buf, state
end
local function settle(buf, state)
  assert(
    vim.wait(3000, function()
      return sessions.is_current(buf, state.map)
    end, 5),
    "output did not rebuild from source"
  )
end
local function apply(buf, map, text_edits, encoding)
  return sessions.edit_output(buf, map, function(output)
    vim.lsp.util.apply_text_edits(text_edits, output, encoding)
  end)
end
local function edit(first, last, text)
  return {
    range = { start = { line = 0, character = first }, ["end"] = { line = 0, character = last } },
    newText = text,
  }
end

local buf, state = fixture('local x=1; local y=2; {{ "dynamic" }}\n')
local before = util.buffer_text(buf)
local changed, err = apply(buf, state.map, { edit(7, 7, " "), edit(8, 8, " "), edit(18, 18, " ") }, "utf-16")
assert(changed, err)
assert(util.buffer_text(buf) == 'local x = 1; local y =2; {{ "dynamic" }}\n')
assert(state.map == nil)
settle(buf, state)
assert(sessions.is_current(buf, state.map))
vim.api.nvim_buf_call(buf, function()
  vim.cmd.undo()
end)
assert(util.buffer_text(buf) == before, "one undo must restore the whole operation")

-- A safe edit beside a generated edit must not partially commit.
buf, state = fixture('local x=1; {{ "dynamic" }}\n')
before = util.buffer_text(buf)
local original_output, original_map = util.buffer_text(state.buf), assert(state.map)
local before_renders = renders
changed, err = apply(buf, state.map, { edit(7, 7, " "), edit(11, 18, "changed") }, "utf-16")
assert(changed == nil and err)
assert(state.map == nil and not sessions.is_current(buf, original_map))
settle(buf, state)
assert(util.buffer_text(buf) == before and util.buffer_text(state.buf) == original_output)
assert(state.map ~= original_map)
assert(renders == before_renders, "rejected formatting re-executed an unchanged skeleton")
assert(vim.bo[state.buf].readonly and not vim.bo[state.buf].modifiable and not vim.bo[state.buf].modified)
-- Partial formatting can break a quote pair split across dynamic/static text.
local quote_buf, quote_state = fixture('local x = {{ `"` }}hello"\n')
local quote_trace = assert(sessions.snapshot(quote_buf))
local wanted = "local x = 'hello'\n"
local merge_plan = require("vimoi.merge.plan")
local partial = merge_plan.plan(quote_trace, wanted, require("vimoi.compare.diff_hunks").compute(wanted, quote_trace))
assert(#partial.edits > 0 and #partial.skipped > 0)
local partial_source, _, partial_edits = merge_plan.apply_source_edits(quote_trace, partial.edits)
local partial_trace = assert(source_map.rebuild_after_edits(quote_trace, assert(partial_source), assert(partial_edits)))
assert(partial_trace.output == "local x = \"hello'\n")
assert(loadstring(partial_trace.output) == nil, "partial formatting unexpectedly remained valid Lua")
assert(not apply(quote_buf, quote_state.map, { edit(10, 11, "'"), edit(16, 17, "'") }, "utf-16"))
settle(quote_buf, quote_state)
assert(util.buffer_text(quote_buf) == quote_trace.source)
local accepted, reason = sessions.edit_output(buf, state.map, function()
  return false, "fixture failure"
end)
assert(not accepted and reason == "fixture failure")
settle(buf, state)
-- Malformed result still restores the buffer options.
changed, err = apply(buf, state.map, { {} }, "utf-16")
assert(changed == nil and err)
settle(buf, state)
assert(util.buffer_text(state.buf) == original_output)
-- Boundary ambiguity is rejected, without asking the user.
buf, state = fixture("a{{ if true }}b{{ end }}c\n")
changed, err = apply(buf, state.map, { edit(1, 1, "X") }, "utf-16")
assert(changed == nil and err)
settle(buf, state)
-- Unicode uses the client's encoding; literal braces reuse re-add escaping.
buf, state = fixture("键=1\n")
assert(apply(buf, state.map, { edit(2, 3, "{{") }, "utf-16"))
settle(buf, state)
assert(util.buffer_text(state.buf) == "键={{\n")
assert(assert(await(source_map.trace, util.buffer_text(buf))).output == "键={{\n")
-- Stale source and rendering context cannot accept results.
local map = state.map
util.set_buffer_text(buf, "changed\n")
assert(not apply(buf, map, {}, "utf-16"))

-- Generic edits run in output context; callbacks can wait for external formatters.
buf, state = fixture("local x=1\n")
vim.bo[buf].filetype = "gotmpl"
assert(sessions.edit_output(buf, assert(state.map), function(output)
  assert(vim.api.nvim_get_current_buf() == output and output == state.buf)
  assert(not sessions.is_current(buf, state.map) and not sessions.snapshot(buf))
  assert(not sessions.rebuild(buf))
  assert(not sessions.edit_output(buf, state.map, function()
    error("re-entered")
  end))
  vim.api.nvim_buf_set_text(output, 0, 7, 0, 8, { " = " })
end))
assert(util.buffer_text(buf) == "local x = 1\n")
settle(buf, state)
local tick = vim.api.nvim_buf_get_changedtick(buf)
before_renders = renders
assert(sessions.edit_output(buf, assert(state.map), function() end) == false)
assert(state.map == nil)
settle(buf, state)
assert(vim.api.nvim_buf_get_changedtick(buf) == tick)
assert(renders == before_renders, "unchanged formatting re-executed its skeleton")
-- Errors after output mutation rebuild from source, even if the formatter locks output.
local text = util.buffer_text(state.buf)
local output, old_map = state.buf, assert(state.map)
assert(not sessions.edit_output(buf, assert(state.map), function(draft)
  vim.api.nvim_buf_set_text(draft, 0, 0, 0, 0, { "bad" })
  vim.bo[draft].modifiable = false
  error("formatter failed")
end))
assert(state.map == nil and not sessions.is_current(buf, old_map))
assert(vim.bo[output].readonly and not vim.bo[output].modifiable and not vim.bo[output].modified)
settle(buf, state)
assert(state.buf == output and not next(state.subscribers), "recovery replaced output or leaked its subscription")
assert(util.buffer_text(state.buf) == text and not state.editing)
-- Waiting callbacks must never overwrite newer source text.
local stop = sessions.register(buf, function() end)
assert(not sessions.edit_output(buf, assert(state.map), function(draft)
  vim.schedule(function()
    util.set_buffer_text(buf, "newer\n")
  end)
  assert(vim.wait(1000, function()
    return util.buffer_text(buf) == "newer\n"
  end, 10))
  vim.wait(30, function()
    return false
  end, 5)
  assert(not sessions.is_current(buf, state.map))
  vim.api.nvim_buf_set_text(draft, 0, 0, 0, 0, { "stale" })
end))
assert(util.buffer_text(buf) == "newer\n" and state.map == nil and not state.editing)
assert(
  vim.wait(2000, function()
    return sessions.is_current(buf, state.map) and util.buffer_text(state.buf) == "newer\n"
  end, 10),
  "source refresh did not resume after waiting formatter"
)
stop()

-- Partial edits return source results before output is rebuilt, even if the draft is locked.
buf, state = fixture('local x=1\nkeep\n{{ "dynamic" }}\n')
output, old_map = state.buf, assert(state.map)
local partial_changed, partial_error = sessions.edit_output(buf, old_map, function(draft)
  util.set_buffer_text(draft, "local x = 1\nkeep\nCHANGED\n")
  vim.bo[draft].modifiable = false
end, { mode = "partial" })
assert(partial_changed and not partial_error)
assert(util.buffer_text(buf) == 'local x = 1\nkeep\n{{ "dynamic" }}\n')
assert(state.map == nil and state.buf == output)
settle(buf, state)
assert(util.buffer_text(output) == "local x = 1\nkeep\ndynamic\n")
assert(state.map ~= old_map and not next(state.subscribers))

-- Failed rebuilding never exposes the formatter draft through a current map.
local failure, published = nil, 0
local notify, refresh_errors = vim.notify, {}
vim.notify = function(message)
  refresh_errors[#refresh_errors + 1] = message
end
stop = sessions.register(buf, function(rendered, error)
  failure = error
  if rendered and not error then
    published = published + 1
  end
end, { initial = false })
assert(not sessions.edit_output(buf, state.map, function(draft)
  util.set_buffer_text(draft, "bad draft\n")
  util.set_buffer_text(buf, "{{ if")
end))
assert(
  vim.wait(3000, function()
    return failure ~= nil
  end, 5),
  "source error was not reported after formatter cancellation"
)
vim.notify = notify
assert(#refresh_errors == 1 and refresh_errors[1]:find(assert(failure), 1, true))
assert(state.map == nil and not state.editing and published == 0)
assert(not sessions.snapshot(buf))
util.set_buffer_text(buf, "recovered\n")
settle(buf, state)
assert(published == 1 and not failure and util.buffer_text(state.buf) == "recovered\n")
stop()

-- Source teardown during a callback must not recreate its session or output.
buf, state = fixture("closing\n")
output = state.buf
assert(not sessions.edit_output(buf, state.map, function()
  vim.api.nvim_buf_delete(buf, { force = true })
end))
assert(not vim.api.nvim_buf_is_valid(output) and not state.editing)
cli.execute_template = execute
print(
  "Output edits: callbacks, wait/re-entry, atomic planning, source recovery, undo, encoding and stale-source cancellation verified"
)
