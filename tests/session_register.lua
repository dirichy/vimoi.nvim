-- One registry serves live consumers and one-shot render waits.
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, highlight = { mode = "disabled" } })
local api, util = vim.api, require("vimoi.core.util")
local renderer = require("vimoi.render.source_map")
local sessions = require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local requests = {}
package.loaded["vimoi.render.source_map"] = setmetatable({
  trace_async = function(source, opts, callback)
    local request = { source = source, opts = opts, callback = callback, cancelled = false }
    requests[#requests + 1] = request
    return {
      cancel = function()
        request.cancelled = true
      end,
    }
  end,
}, { __index = renderer })
local function wait_for(predicate)
  assert(vim.wait(3000, predicate, 5), "output registration did not settle")
end
local function deliver(request)
  request.callback(assert(await(renderer.trace, request.source, { init = request.opts.init })))
end
local source = api.nvim_create_buf(true, false)
util.set_buffer_text(source, 'value={{ "A" }}\n')
local live, once = 0, 0
local stop = sessions.register(source, function(state)
  assert(state)
  live = live + 1
end)
sessions.register(source, function(state)
  assert(state)
  once = once + 1
end, { once = true })
wait_for(function()
  return #requests == 1
end)
deliver(requests[1])
assert(live == 1 and once == 1)
local state = sessions.get(source)
assert(vim.tbl_count(state.subscribers) == 1)

-- Cached callbacks remain asynchronous and can be unregistered before delivery.
local cached = 0
local stop_cached = sessions.register(source, function()
  cached = cached + 1
end, { once = true })
stop_cached()
local drained = false
vim.schedule(function()
  drained = true
end)
wait_for(function()
  return drained
end)
assert(cached == 0)

local other, cancelled = 0, false
local stop_other = sessions.register(source, function(rendered, err)
  if rendered then
    other = other + 1
  else
    cancelled = err == "command cancelled"
  end
end, { initial = false })
util.set_buffer_text(source, 'value={{ "B" }}\n')
wait_for(function()
  return #requests == 2
end)
stop()
assert(not requests[2].cancelled, "one consumer stopped another consumer's render")
deliver(requests[2])
assert(live == 1 and once == 1 and other == 1)

-- Errors use the same callback. One-shot consumers leave the live registry.
local failure
sessions.register(source, function(_, err)
  failure = err
end, { once = true, initial = false })
util.set_buffer_text(source, "{{ if")
wait_for(function()
  return failure ~= nil
end)
assert(vim.tbl_count(state.subscribers) == 1 and util.buffer_text(state.buf) == "value=B\n")

util.set_buffer_text(source, 'value={{ "C" }}\n')
wait_for(function()
  return #requests == 3
end)
local stop_wait = sessions.register(source, function(rendered, err)
  assert(not rendered and err == "command cancelled")
end, { once = true })
stop_wait(true)
wait_for(function()
  return cancelled
end)
assert(requests[3].cancelled)
deliver(requests[3])
assert(util.buffer_text(state.buf) == "value=B\n", "late cancelled output replaced the last good render")
stop_other()

-- Cancelling before debounce expires must not start a password-helper-like
-- command even while another live consumer remains subscribed.
local queued = api.nvim_create_buf(true, false)
util.set_buffer_text(queued, 'queued={{ "yes" }}\n')
local before = #requests
local notified = false
local stop_live = sessions.register(queued, function(_, err)
  notified = err ~= nil
end)
local stop_queued = sessions.register(queued, function()
  error("cancelled registration was called")
end, { once = true })
stop_queued(true)
wait_for(function()
  return notified
end)
assert(not vim.wait(200, function()
  return #requests > before
end, 5), "cancelled debounce still started a render")
util.set_buffer_text(queued, 'queued={{ "edited" }}\n')
wait_for(function()
  return #requests == before + 1
end)
stop_live()
wait_for(function()
  return requests[#requests].cancelled
end)
api.nvim_buf_delete(queued, { force = true })
api.nvim_buf_delete(source, { force = true })
assert(not api.nvim_buf_is_valid(state.buf))

-- Subscriber failures must not interrupt publication or strand formatter recovery.
source = api.nvim_create_buf(false, true)
util.set_buffer_text(source, "one\n")
state = sessions.update(source, assert(await(renderer.trace, "one\n")))
local next_trace = assert(await(renderer.trace, "two\n"))
local notify, messages = vim.notify, {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
local healthy = 0
sessions.register(source, function()
  error("subscriber failure")
end, { once = true, initial = false })
sessions.register(source, function(rendered)
  assert(rendered and sessions.is_current(source, rendered.map))
  healthy = healthy + 1
end, { once = true, initial = false })
util.set_buffer_text(source, "two\n")
local published, publish_error = pcall(sessions.update, source, next_trace)
assert(published, publish_error)
wait_for(function()
  return #messages == 1
end)
assert(healthy == 1 and not next(state.subscribers))
assert(messages[1]:find("subscriber failure", 1, true))

-- Cached delivery uses the same exception boundary.
sessions.register(source, function()
  error("cached subscriber failure")
end, { once = true })
wait_for(function()
  return #messages == 2
end)
assert(messages[2]:find("cached subscriber failure", 1, true) and not next(state.subscribers))

sessions.register(source, function()
  error("recovery subscriber failure")
end, { once = true, initial = false })
assert(sessions.edit_output(source, assert(state.map), function(output)
  util.set_buffer_text(output, "three\n")
end))
wait_for(function()
  return sessions.is_current(source, state.map) and #messages == 3
end)
assert(messages[3]:find("recovery subscriber failure", 1, true))
assert(util.buffer_text(source) == "three\n" and util.buffer_text(state.buf) == "three\n")
assert(not next(state.subscribers), "failed subscriber stranded the recovery subscription")

-- A callback can start another output edit; other one-shot consumers must wait for its result.
next_trace = assert(await(renderer.trace, "trigger\n"))
local reentrant, received = 0, 0
for _ = 1, 2 do
  sessions.register(source, function(rendered)
    reentrant = reentrant + 1
    if reentrant == 1 then
      assert(sessions.edit_output(source, assert(rendered.map), function(output)
        util.set_buffer_text(output, "four\n")
      end))
    else
      assert(sessions.is_current(source, rendered.map), "subscriber received a formatter draft")
      received = received + 1
    end
  end, { once = true, initial = false })
end
util.set_buffer_text(source, "trigger\n")
sessions.update(source, next_trace)
assert(reentrant == 1, "publication continued after its mapping was invalidated")
wait_for(function()
  return sessions.is_current(source, state.map) and received == 1
end)
assert(util.buffer_text(state.buf) == "four\n" and not next(state.subscribers))
assert(#messages == 3)
vim.notify = notify
api.nvim_buf_delete(source, { force = true })
print("session register: live/once/cached callbacks, exception isolation, recovery, cancellation and cleanup verified")
