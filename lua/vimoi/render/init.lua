-- One source session owns rendered state and its attached views.
-- Windows remain Neovim resources; destroying a view only exits plugin mode.
local M = {}
local api = vim.api
local edits = require("vimoi.core.buffer_edits")
local util = require("vimoi.core.util")
local cli = require("vimoi.core.cli")

---@class VimoiOutputMap: VimoiSourceMap
---@field tick integer Source buffer version represented by this map.
---@field validate boolean
---@field validation_target? string
---@field context_generation integer Rendering context represented by this map.
---@field path string Source path represented by this map.
---@field source_size integer
---@field output_size integer
---@field source_eol boolean

---@class VimoiSessionOptions
---@field once? boolean Unregister after the first result.
---@field initial? boolean Deliver an already current result; defaults to true.
---@field validate? boolean Override the source session’s validation mode.
---@field target? string Explicit target path when overriding validation for a file pair.

---@class VimoiSourceSession
---@field buf integer Read-only rendered buffer shared by all consumers.
---@field views table<VimoiTemplateView, boolean> Attached window views.
---@field editing? boolean Formatter or merge choice is pending; consumers cannot use output.
---@field map? VimoiOutputMap Last successful mapping; complete text stays in buffers.
---@field subscribers table<function, VimoiSessionOptions> Output-change callbacks.
---@field automatic? fun(cancel_render?: boolean) Combined automatic subscription.
---@field check? function Shared debounced render computation.
---@field tick? integer Source version represented by prepared/root.
---@field root? TSNode Current syntax tree for template diagnostics.
---@field prepared? VimoiPreparedTrace Temporary input while rendering.
---@field error_parts? VimoiPreparedTrace Source slots and tag positions in a failed skeleton.
---@field skeleton? string Current execution cache key, including context prelude.
---@field prefix? string
---@field init? boolean
---@field context_generation? integer Execution cache version, including failures.
---@field rendered_skeleton? string Cached execution of skeleton.
---@field error? string Current render failure; no mapping is current while this is set.
---@field request? table Identity of the current render request.
---@field cancelled? boolean Explicit cancellation also blocks a queued render.
---@field validate boolean
---@field validation_target? string Explicit target path; otherwise use the managed target.
---@field target_path? string Managed target corresponding to source_path.
---@field initialized? boolean Nil while constructing; false caches construction failure, true enables rendering.
---@field job? { cancel: fun(), cancelled?: boolean }
---@field source_path? string Source path used for native host root discovery.

---@type table<integer, VimoiSourceSession>
local buffers = {}

---@param source integer
---@return VimoiSourceSession
function M.get(source)
  local state = buffers[source]
  if state and api.nvim_buf_is_valid(state.buf) and not api.nvim_buf_is_loaded(state.buf) then
    api.nvim_buf_delete(state.buf, { force = true })
  end
  local source_path = api.nvim_buf_get_name(source)
  if not state or not api.nvim_buf_is_loaded(state.buf) then
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = ""
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].undolevels = -1
    vim.bo[buf].readonly = true
    vim.bo[buf].modifiable = false
    vim.b[buf].vimoi_output_source = source
    api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function()
        util.notify("rendered buffers cannot be saved", "output", vim.log.levels.ERROR)
      end,
    })
    state = state or { subscribers = {}, views = {}, validate = require("vimoi").config.render.validate }
    state.buf, state.map, state.source_path = buf, nil, nil
    buffers[source] = state
  end
  if state.source_path ~= source_path then
    local path = source_path:match("^%a[%w+.-]*://") and "" or source_path
    local target = path ~= ""
        and cli.source_root
        and vim.fs.relpath(cli.source_root, path)
        and cli.counterpart_path(path)
      or nil
    path = target and target ~= "" and target or path:gsub("%.tmpl$", "")
    local directory = path ~= "" and vim.fs.dirname(path) or vim.fn.getcwd()
    local basename = path ~= "" and vim.fs.basename(path) or "buffer"
    api.nvim_buf_set_name(state.buf, directory .. "/.vimoi-" .. source .. "-" .. basename)
    state.source_path, state.target_path = source_path, target
  end
  local filetype = vim.b[source].vimoi_template_filetype
  if filetype == "gotmpl" or filetype == "template" then
    filetype = nil
  end
  if vim.bo[state.buf].filetype ~= (filetype or "") then
    -- Intentionally allow normal FileType hooks; readonly/nomodifiable guard output.
    -- Handle concrete plugin conflicts if they arise, rather than suppressing events.
    vim.bo[state.buf].filetype = filetype or ""
  end
  local target = state.validation_target or state.target_path
  local init = require("vimoi.core.source").init_template_names[vim.fs.basename(source_path)]
  if state.initialized == nil and (not state.validate or not target or target == "" or init) then
    state.initialized = true
  end
  return state
end

---@param source integer
---@param state VimoiSourceSession
---@return boolean
local function current(source, state)
  return not state.editing
    and state.initialized == true
    and api.nvim_buf_is_loaded(state.buf)
    and state.map ~= nil
    and not state.error
    and not state.request
    and state.map.validate == state.validate
    and state.map.validation_target == state.validation_target
    and state.map.tick == api.nvim_buf_get_changedtick(source)
    and state.map.source_eol == vim.bo[source].endofline
    and state.map.path == api.nvim_buf_get_name(source)
    and state.map.context_generation == cli.context_generation
end

---Whether this exact mapping still represents the current source and output.
---@param source integer
---@param map VimoiOutputMap
---@return boolean
function M.is_current(source, map)
  local state = buffers[source]
  return state ~= nil and state.map == map and current(source, state)
end

---Materialize text only for a render/merge operation, never retain it in state.
---@param source integer
---@return VimoiSourceMapTrace?
function M.snapshot(source)
  local state = M.get(source)
  if not current(source, state) then
    return
  end
  local map = assert(state.map)
  local snapshot =
    require("vimoi.render.source_map").snapshot(map, util.buffer_text(source), util.buffer_text(state.buf))
  ---@cast snapshot VimoiSourceMapTrace
  snapshot.skeleton, snapshot.prefix, snapshot.init = assert(state.skeleton), assert(state.prefix), state.init == true
  snapshot.context_generation, snapshot.rendered_skeleton = map.context_generation, assert(state.rendered_skeleton)
  return snapshot
end

local function deliver(state, callback, err)
  local opts = state.subscribers[callback]
  if not opts then
    return
  end
  if opts.once then
    state.subscribers[callback] = nil
  end
  local ok, callback_error = pcall(callback, not err and state or nil, err or state.error)
  if not ok then
    -- Reporting is deferred too, so custom notification handlers cannot interrupt publication.
    vim.schedule(function()
      util.notify(tostring(callback_error), "render callback", vim.log.levels.ERROR)
    end)
  end
end

-- Snapshot callbacks so registering/unregistering inside a callback is safe.
local function publish(state, err)
  local map = state.map
  for _, callback in ipairs(vim.tbl_keys(state.subscribers)) do
    -- A callback may start another edit or publish a newer mapping.
    if state.editing or state.map ~= map then
      return
    end
    deliver(state, callback, err)
  end
end

---@param state VimoiSourceSession
local function cancel_request(state)
  state.request = nil
  if state.job then
    state.job.cancel()
    state.job = nil
  end
end

-- One owner switches the execution key and retires its cached result/request.
---@param state VimoiSourceSession
---@param prepared VimoiPreparedTrace
---@return boolean changed
local function set_prepared(state, prepared)
  local changed = state.skeleton ~= prepared.skeleton
    or state.init ~= prepared.init
    or state.context_generation ~= prepared.context_generation
  if changed then
    cancel_request(state)
    state.rendered_skeleton, state.error = nil, nil
  end
  state.prepared = prepared
  state.skeleton, state.prefix, state.init = prepared.skeleton, prepared.prefix, prepared.init
  state.context_generation = prepared.context_generation
  return changed
end

---@param source integer
---@param trace VimoiSourceMapTrace Temporary completed render or merge candidate.
---@return VimoiSourceSession
function M.update(source, trace)
  local state = M.get(source)
  if state.editing or current(source, state) then
    return state
  end
  if state.initialized ~= true then
    if state.check then
      state.check()
    end
    return state
  end
  cancel_request(state)
  local before = util.buffer_text(state.buf)
  if before ~= trace.output then
    vim.bo[state.buf].readonly, vim.bo[state.buf].modifiable = false, true
    local ok, err = pcall(edits.apply, state.buf, before, trace.output, edits.diff(before, trace.output))
    vim.bo[state.buf].modifiable, vim.bo[state.buf].readonly, vim.bo[state.buf].modified = false, true, false
    if not ok then
      error(err)
    end
  end
  local map = require("vimoi.render.source_map").mapping(trace)
  ---@cast map VimoiOutputMap
  map.tick, map.path = api.nvim_buf_get_changedtick(source), api.nvim_buf_get_name(source)
  map.validate, map.validation_target = state.validate, state.validation_target
  map.context_generation, map.source_eol = trace.context_generation, trace.source:sub(-1) == "\n"
  state.map = map
  state.skeleton, state.prefix, state.init = trace.skeleton, trace.prefix, trace.init
  state.context_generation, state.rendered_skeleton = trace.context_generation, trace.rendered_skeleton
  state.prepared, state.root, state.error_parts, state.error = nil, nil, nil, nil
  publish(state)
  return state
end

---Run an output formatter, then use the shared merge implementation.
---Consumers stay suspended while a formatter or interactive choice is pending.
---Afterwards invalidate output and rebuild from current source through the session.
---@param source integer
---@param map VimoiOutputMap Request snapshot.
---@param edit fun(output: integer): boolean?, string? # Return false/error to cancel.
---@param opts? VimoiMergeOptions Defaults to atomic.
---@return boolean? changed
---@return string? error
---@return VimoiSkippedHunk[]? issues
---@return VimoiBufferEdit[]? edits Applied source edits in old coordinates.
function M.edit_output(source, map, edit, opts)
  opts = opts or { mode = "atomic" }
  if not M.is_current(source, map) then
    return nil, "source or rendering context changed; edit cancelled"
  end
  if not vim.bo[source].modifiable or vim.bo[source].readonly then
    return nil, "source buffer is not writable"
  end
  local state = M.get(source)
  local trace = assert(M.snapshot(source))
  local output = state.buf
  local result, issues, output_tick
  local cancelled = false
  local function valid()
    return buffers[source] == state
      and api.nvim_buf_is_loaded(source)
      and api.nvim_buf_is_loaded(output)
      and state.buf == output
      and state.validate == map.validate
      and state.validation_target == map.validation_target
      and vim.bo[source].endofline == map.source_eol
      and api.nvim_buf_get_changedtick(source) == map.tick
      and api.nvim_buf_get_name(source) == map.path
      and cli.context_generation == map.context_generation
      and vim.bo[source].modifiable
      and not vim.bo[source].readonly
      and (not output_tick or api.nvim_buf_get_changedtick(output) == output_tick)
  end
  state.editing = true
  local ok, err = pcall(function()
    vim.bo[output].readonly, vim.bo[output].modifiable = false, true
    local accepted, edit_error
    api.nvim_buf_call(output, function()
      accepted, edit_error = edit(output)
    end)
    if edit_error then
      error(edit_error, 0)
    elseif accepted == false then
      cancelled = true
      return
    end
    if not valid() then
      error("source or rendering context changed; output edit cancelled", 0)
    end
    output_tick = api.nvim_buf_get_changedtick(output)
    local merge_error
    result, merge_error, issues = require("vimoi.merge.apply").apply(source, trace, util.buffer_text(output), {
      mode = opts.mode or "atomic",
      view = opts.view,
      check = valid,
    })
    if not result then
      error(merge_error or "output edit cancelled", 0)
    end
  end)
  state.map = nil
  if api.nvim_buf_is_loaded(output) then
    vim.bo[output].modifiable, vim.bo[output].readonly, vim.bo[output].modified = false, true, false
  end
  state.editing = nil
  if buffers[source] == state and api.nvim_buf_is_loaded(source) then
    -- Keep recovery active even when no persistent consumer is registered.
    M.register(source, function(_, refresh_error)
      if refresh_error then
        util.notify(refresh_error, "output", vim.log.levels.ERROR)
      end
    end, { once = true, initial = false })
    assert(state.check)(true)
  end
  if not ok then
    return nil, tostring(err), issues
  end
  if cancelled then
    return
  end
  return #result.edits > 0, nil, result.reasons, result.edits
end

---Refresh literal-only edits synchronously from the cached skeleton execution.
---Structural/context changes return nil and use the shared asynchronous request.
---@param source integer
---@return VimoiSourceMapTrace?, boolean? schedule_render
function M.rebuild(source)
  local state = M.get(source)
  if state.editing then
    return nil, false
  end
  if current(source, state) then
    return M.snapshot(source)
  end
  if state.error or state.initialized ~= true or not state.map or state.map.path ~= api.nvim_buf_get_name(source) then
    return nil, true
  end
  local source_map = require("vimoi.render.source_map")
  local prepared = source_map.prepare(util.buffer_text(source), { buf = source, init = state.init })
  if not prepared then
    return nil, true
  end
  local changed = set_prepared(state, prepared)
  if not state.rendered_skeleton then
    return nil, changed
  end
  local trace = source_map.restore(prepared, state.rendered_skeleton)
  if trace then
    M.update(source, trace)
  end
  return trace, false
end

local function cancel(source, state)
  state.cancelled = true
  cancel_request(state)
  state.prepared = nil
  vim.schedule(function()
    if buffers[source] == state then
      publish(state, "command cancelled")
    end
  end)
end

-- Construction uses disk text and a private parser. Buffer edits only queue later rendering.
local function construct(source, state)
  if state.request then
    return
  end
  local request = {}
  state.request = request
  state.prepared, state.root, state.error_parts = nil, nil, nil
  vim.schedule(function()
    if buffers[source] ~= state or state.request ~= request then
      return
    end
    util.async(function()
      local source_map = require("vimoi.render.source_map")
      local source_path = api.nvim_buf_get_name(source)
      local baseline, err = util.read_file(source_path)
      local trace, actual
      local prefix = source_map.context_prefix(source, false)
      if baseline then
        trace, err, actual = util.await(function(done)
          local jobs, remaining, settled = {}, 2, false
          local render_error, original_error
          local construction = { cancelled = false }
          state.job = construction
          function construction.cancel()
            if settled then
              return
            end
            settled, construction.cancelled = true, true
            for _, job in pairs(jobs) do
              job.cancel()
            end
            done(nil, "command cancelled")
          end
          local function finish()
            if settled then
              return
            end
            for _, job in pairs(jobs) do
              if job.cancelled then
                return construction.cancel()
              end
            end
            remaining = remaining - 1
            local error = render_error or original_error
            if remaining > 0 and not error then
              return
            end
            settled = true
            if error then
              for _, job in pairs(jobs) do
                job.cancel()
              end
            end
            done(trace, error, actual)
          end
          -- Execute the untouched source with the same context as the skeleton.
          jobs[1] = cli.execute_template(prefix .. baseline, {
            callback = function(output, error)
              actual, original_error = output, error
              finish()
            end,
          })
          if not settled then
            jobs[2] = source_map.trace_async(baseline, { prefix = prefix }, function(result, error)
              trace, render_error = result, error
              finish()
            end)
          end
        end)
      end
      if buffers[source] ~= state or state.request ~= request then
        return
      end
      if trace and actual and actual ~= trace.output then
        err = "sentinel rendering differs from original template output"
      end
      if state.job and state.job.cancelled then
        cancel(source, state)
        return
      end
      state.job, state.request = nil, nil
      state.initialized, state.error = err == nil, err
      if err then
        state.check()
        return
      end
      if trace then
        state.skeleton, state.prefix, state.init = trace.skeleton, trace.prefix, trace.init
        state.context_generation, state.rendered_skeleton = trace.context_generation, trace.rendered_skeleton
      end
      if
        trace
        and trace.context_generation == cli.context_generation
        and source_path == api.nvim_buf_get_name(source)
        and trace.source == util.buffer_text(source)
      then
        M.update(source, trace)
      else
        state.check()
      end
    end)
  end)
end

---@param buf integer
---@param state VimoiSourceSession
---@return { tick: integer, eol: boolean, syntax?: boolean, cached?: boolean }?
local function check(buf, state)
  M.get(buf)
  if state.initialized == nil then
    return
  end
  if current(buf, state) then
    return { tick = assert(state.map).tick, eol = state.map.source_eol, cached = true }
  end
  local source_map = require("vimoi.render.source_map")
  local source = util.buffer_text(buf)
  local eol = vim.bo[buf].endofline
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "gotmpl")
  local root
  if ok and parser then
    local tree = parser:parse()[1]
    root = tree and tree:root()
    if not root then
      return
    end
  end
  if state.initialized == false then
    state.root = root
    return { tick = api.nvim_buf_get_changedtick(buf), eol = eol }
  end
  if root and root:has_error() then
    cancel_request(state)
    state.root, state.prepared, state.rendered_skeleton, state.skeleton = root, nil, nil, nil
    return { tick = vim.api.nvim_buf_get_changedtick(buf), eol = eol, syntax = true }
  end
  local source_files = require("vimoi.core.source")
  local init = source_files.init_template_names[vim.fs.basename(vim.api.nvim_buf_get_name(buf))] == true
  local prepared, prepare_error = source_map.prepare(source, { buf = buf, init = init })
  if not prepared then
    cancel_request(state)
    state.root, state.prepared, state.error, state.skeleton = root, nil, prepare_error, nil
    return { tick = api.nvim_buf_get_changedtick(buf), eol = eol }
  end
  set_prepared(state, prepared)
  state.root, state.tick = root, vim.api.nvim_buf_get_changedtick(buf)
  if state.rendered_skeleton ~= nil or state.error then
    return { tick = state.tick, eol = assert(state.prepared).source:sub(-1) == "\n" }
  end
  if state.request then
    return
  end
  local request, context_generation = {}, cli.context_generation
  state.request = request
  -- The renderer completes prepared in place; newer edits may replace state.prepared.
  local rendered_skeleton, err = util.await(function(done)
    state.job = source_map.trace_async(source, { init = init, buf = buf, prepared = prepared }, function(trace, err)
      done(trace and trace.rendered_skeleton, err)
    end)
  end)
  -- Always retire this request before deciding whether to publish.
  -- An old completion must never clear a newer request's state.
  if buffers[buf] ~= state or state.request ~= request then
    return
  end
  local cancelled = state.job and state.job.cancelled
  state.job, state.request = nil, nil
  if cancelled then
    cancel(buf, state)
    return
  end
  if context_generation ~= cli.context_generation then
    return
  end
  state.error, state.rendered_skeleton = err, rendered_skeleton
  return { tick = state.tick, eol = assert(state.prepared).source:sub(-1) == "\n" }
end

-- Static edits rebuild from the cached skeleton on the next event-loop turn.
-- Structural edits share one trailing debounce before starting another render.
local function refresh_now(source, state)
  if buffers[source] ~= state or state.editing or not next(state.subscribers) then
    return
  end
  M.get(source)
  if not current(source, state) then
    state.cancelled = nil
    if state.initialized == nil then
      construct(source, state)
    else
      local immediate = state.skeleton == nil
      local trace, schedule = M.rebuild(source)
      if trace then
        return
      end
      if schedule then
        assert(state.check)(immediate)
      end
    end
  end
end

local function refresh(source, deferred)
  local state = buffers[source]
  if not state or not next(state.subscribers) then
    return
  end
  if deferred then
    local cancelled = state.cancelled
    vim.schedule(function()
      if state.cancelled ~= cancelled then
        return
      end
      refresh_now(source, state)
    end)
  else
    refresh_now(source, state)
  end
end

---Register output changes; stop(true) also cancels the shared source render.
---@param source integer
---@param callback fun(output: VimoiSourceSession?, error: string?)
---@param opts? VimoiSessionOptions
---@return fun(cancel_render?: boolean) stop
function M.register(source, callback, opts)
  local state = M.get(source)
  opts = opts or {}
  state.subscribers[callback] = opts
  if
    opts.validate ~= nil
    and (
      state.validate ~= opts.validate
      or (opts.validate and opts.target and (state.validation_target or state.target_path) ~= opts.target)
    )
  then
    cancel_request(state)
    if state.initialized == false then
      state.error = nil
    end
    state.validate, state.validation_target, state.initialized = opts.validate, opts.target, nil
  end
  if not state.check then
    local revision = 0
    local function is_active()
      return buffers[source] == state
        and not state.editing
        and not state.cancelled
        and next(state.subscribers) ~= nil
        and api.nvim_buf_is_loaded(source)
    end
    state.check = function(immediate)
      revision = revision + 1
      local queued_revision = revision
      vim.defer_fn(function()
        if queued_revision ~= revision or not is_active() then
          return
        end
        util.async(function()
          local result = check(source, state)
          if not result or not is_active() then
            return
          end
          if result.tick ~= api.nvim_buf_get_changedtick(source) or result.eol ~= vim.bo[source].endofline then
            -- The render result is already cached; only restore the newer
            -- source text, without waiting for another structural debounce.
            if queued_revision == revision then
              state.check(true)
            end
            return
          end
          if result.syntax then
            state.error = "template contains Tree-sitter parse errors"
          elseif result.cached then
            publish(state)
          elseif not state.error then
            local trace, err =
              require("vimoi.render.source_map").restore(assert(state.prepared), state.rendered_skeleton)
            state.error = err
            if trace then
              M.update(source, trace)
            end
          end
          if state.error then
            state.error_parts = state.prepared
            state.prepared = nil
            publish(state)
          end
        end)
      end, immediate and 0 or require("vimoi").config.render.debounce)
    end
    api.nvim_buf_attach(source, false, {
      on_lines = function()
        refresh(source, true)
      end,
      on_reload = function()
        refresh(source, true)
      end,
    })
  end
  if opts.initial ~= false and current(source, state) then
    vim.schedule(function()
      if buffers[source] ~= state or not state.subscribers[callback] then
        return
      end
      if current(source, state) then
        deliver(state, callback)
      else
        refresh(source)
      end
    end)
  else
    refresh(source)
  end
  return function(cancel_render)
    if not state.subscribers[callback] then
      return
    end
    state.subscribers[callback] = nil
    if cancel_render then
      cancel(source, state)
    elseif not next(state.subscribers) then
      -- A synchronous view replacement can register the same source again.
      vim.schedule(function()
        if buffers[source] == state and not next(state.subscribers) then
          cancel_request(state)
          state.prepared = nil
        end
      end)
    end
  end
end

-- Automatic features share one subscription; explicit views keep their own users.
local function detach_automatic(source, state)
  if state.automatic then
    state.automatic()
    state.automatic = nil
    require("vimoi.editor.diagnostic").clear(source, true)
    if package.loaded["vimoi.editor.host_highlight"] then
      require("vimoi.editor.host_highlight").clear(source)
    end
  end
end

local function update_automatic(source)
  local config = require("vimoi").config
  local diagnostics_enabled = config.diagnostics.enabled
  local rendered_enabled = config.highlight.mode == "rendered"
  if (diagnostics_enabled or rendered_enabled) and vim.bo[source].filetype == "gotmpl" then
    local state = M.get(source)
    if state.automatic then
      state.automatic()
    end
    state.automatic = M.register(source, function(rendered)
      if not rendered then
        return
      end
      if diagnostics_enabled then
        require("vimoi.editor.diagnostic").update(source)
      end
      if rendered_enabled and not rendered.error and rendered.map then
        require("vimoi.editor.host_highlight").update(source, rendered.map)
      end
    end)
  elseif buffers[source] then
    detach_automatic(source, buffers[source])
  end
end

local group = api.nvim_create_augroup("vimoi-sessions", { clear = true })
api.nvim_create_autocmd({ "LspAttach", "LspDetach" }, {
  group = group,
  callback = function(args)
    local source = vim.b[args.buf].vimoi_output_source
    if not source or not api.nvim_buf_is_valid(source) then
      return
    end
    -- Detach also runs while source unload is retiring its rendered buffer.
    api.nvim_exec_autocmds("User", {
      pattern = "Vimoi" .. args.event,
      modeline = false,
      data = { bufnr = source, output_buf = args.buf, client_id = args.data.client_id },
    })
  end,
})
api.nvim_create_autocmd("FileType", {
  group = group,
  callback = function(args)
    update_automatic(args.buf)
  end,
})
api.nvim_create_autocmd("User", {
  group = group,
  pattern = "VimoiHostFiletypeChanged",
  callback = function(args)
    if package.loaded["vimoi.editor.host_highlight"] then
      require("vimoi.editor.host_highlight").clear(args.data.buf)
    end
    local state = buffers[args.data.buf]
    if state then
      state = M.get(args.data.buf)
    end
    if state and current(args.data.buf, state) then
      publish(state)
    else
      refresh(args.data.buf)
    end
  end,
})
api.nvim_create_autocmd({ "BufWritePost", "BufFilePost" }, {
  group = group,
  callback = function(args)
    refresh(args.buf)
  end,
})
api.nvim_create_autocmd("OptionSet", {
  group = group,
  pattern = "endofline",
  callback = function(args)
    refresh(args.buf)
  end,
})
api.nvim_create_autocmd("User", {
  group = group,
  pattern = "VimoiCacheInvalidated",
  callback = function()
    for source in pairs(buffers) do
      refresh(source)
    end
  end,
})
api.nvim_create_autocmd("BufUnload", {
  group = group,
  callback = function(args)
    local state = buffers[args.buf]
    if state then
      for view in pairs(state.views) do
        require("vimoi.compare").close(view)
      end
      detach_automatic(args.buf, state)
      buffers[args.buf] = nil
      cancel_request(state)
      if api.nvim_buf_is_valid(state.buf) then
        api.nvim_buf_delete(state.buf, { force = true })
      end
    else
      local source = vim.b[args.buf].vimoi_output_source
      local owner = source and buffers[source]
      if owner and owner.buf == args.buf then
        owner.map = nil
        require("vimoi.editor.diagnostic").clear(source, true)
        -- Let :bdelete/:bwipeout finish before replacing the shared buffer.
        vim.schedule(function()
          if buffers[source] == owner then
            refresh(source)
          end
        end)
      end
    end
  end,
})

-- The first FileType/explicit view may load this module after buffers already exist.
for _, source in ipairs(api.nvim_list_bufs()) do
  if api.nvim_buf_is_loaded(source) then
    update_automatic(source)
  end
end

return M
