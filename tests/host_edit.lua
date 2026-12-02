---@diagnostic disable: duplicate-set-field -- Observe native buffer notifications and controlled LSP responses.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local await = dofile("tests/helpers/await.lua")
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local util = require("vimoi.core.util")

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
assert(sessions.is_current(buf, state.map))
vim.api.nvim_buf_call(buf, function()
  vim.cmd.undo()
end)
assert(util.buffer_text(buf) == before, "one undo must restore the whole operation")

-- A safe edit beside a generated edit must not partially commit.
buf, state = fixture('local x=1; {{ "dynamic" }}\n')
before = util.buffer_text(buf)
local original_output, original_map = util.buffer_text(state.buf), state.map
changed, err = apply(buf, state.map, { edit(7, 7, " "), edit(11, 18, "changed") }, "utf-16")
assert(changed == nil and err)
assert(util.buffer_text(buf) == before and util.buffer_text(state.buf) == original_output)
assert(sessions.is_current(buf, original_map))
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
assert(util.buffer_text(quote_buf) == quote_trace.source)
local accepted, reason = sessions.edit_output(buf, state.map, function()
  return false, "fixture failure"
end)
assert(not accepted and reason == "fixture failure")
-- Malformed result still restores the buffer options.
changed, err = apply(buf, state.map, { {} }, "utf-16")
assert(changed == nil and err)
assert(util.buffer_text(state.buf) == original_output)
-- Boundary ambiguity is rejected, without asking the user.
buf, state = fixture("a{{ if true }}b{{ end }}c\n")
changed, err = apply(buf, state.map, { edit(1, 1, "X") }, "utf-16")
assert(changed == nil and err)
-- Unicode uses the client's encoding; literal braces reuse re-add escaping.
buf, state = fixture("键=1\n")
assert(apply(buf, state.map, { edit(2, 3, "{{") }, "utf-16"))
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
local tick = vim.api.nvim_buf_get_changedtick(buf)
assert(sessions.edit_output(buf, assert(state.map), function() end) == false)
assert(vim.api.nvim_buf_get_changedtick(buf) == tick)
-- Errors after output mutation roll back the complete result.
local text = util.buffer_text(state.buf)
assert(not sessions.edit_output(buf, assert(state.map), function(output)
  vim.api.nvim_buf_set_text(output, 0, 0, 0, 0, { "bad" })
  error("formatter failed")
end))
assert(util.buffer_text(state.buf) == text and not state.editing)
-- Waiting callbacks must never overwrite newer source text.
local stop = sessions.register(buf, function() end)
assert(not sessions.edit_output(buf, assert(state.map), function(output)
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
  vim.api.nvim_buf_set_text(output, 0, 0, 0, 0, { "stale" })
end))
assert(util.buffer_text(buf) == "newer\n" and util.buffer_text(state.buf) == text and not state.editing)
assert(
  vim.wait(2000, function()
    return sessions.is_current(buf, state.map) and util.buffer_text(state.buf) == "newer\n"
  end, 10),
  "source refresh did not resume after waiting formatter"
)
stop()
print(
  "Output edits: generic callbacks, wait/re-entry, atomic re-add, rollback, undo, encoding and stale-source cancellation verified"
)
