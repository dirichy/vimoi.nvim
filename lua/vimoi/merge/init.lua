-- Put/get one or all hunks in the current diff.
local M = {}
local util = require("vimoi.core.util")
local job = require("vimoi.core.job")
local cli = require("vimoi.core.cli")
local views = require("vimoi.compare")
local native_diff = require("vimoi.compare.native_diff")
local buffer_edits = require("vimoi.core.buffer_edits")
local source_map = require("vimoi.render.source_map")
local sessions = require("vimoi.render")

-- This operation owns both subscriptions; the view stores no merge continuation.
---@param view VimoiTemplateView
local function wait_for_render(view)
  return job.wait("Waiting for template rendering…", function(finish, cancel)
    local changed = vim.api.nvim_create_autocmd("User", {
      pattern = { "VimoiViewClosed", "VimoiViewChanged" },
      callback = function(args)
        if
          args.data.tab ~= view.tab
          or args.data.source_buf ~= view.source_buf
          or args.data.target_buf ~= view.target_buf
        then
          return
        end
        cancel(false)
      end,
    })
    local stop = sessions.register(view.source_buf, function(state, err)
      if not views.is_valid(view) then
        cancel(false)
      else
        finish(state and sessions.snapshot(view.source_buf), err)
      end
    end, { once = true })
    return function(cancel_render)
      vim.api.nvim_del_autocmd(changed)
      stop(cancel_render)
      if cancel_render and view.loading then
        views.close(view)
      end
    end
  end)
end

---@param mode "put"|"get"
---@param all? boolean
local function merge(mode, opts, all)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  local merge_mode = opts.mode or "interactive"
  require("vimoi.merge.apply").validate(merge_mode)
  local requested_buf = vim.api.nvim_get_current_buf()
  local requested_line = vim.api.nvim_win_get_cursor(0)[1]
  local session = views.current()
  if not session and all and vim.wo.diff then
    -- Plain files keep native diff semantics, including unsaved text and undo.
    local peers = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local buf = vim.api.nvim_win_get_buf(win)
      if vim.wo[win].diff and buf ~= requested_buf then
        peers[buf] = true
      end
    end
    local buffers = vim.tbl_keys(peers)
    if #buffers ~= 1 then
      return util.notify("all-hunk transfer requires exactly two diff buffers", "diff", vim.log.levels.ERROR)
    end
    local from = mode == "put" and requested_buf or buffers[1]
    local to = mode == "put" and buffers[1] or requested_buf
    local edits = buffer_edits.diff(util.buffer_text(to), util.buffer_text(from))
    vim.cmd("%diff" .. mode .. " " .. buffers[1])
    return { merged = #edits, skipped = 0, reasons = {} }
  end
  if not session or session.preview then
    return util.notify("current buffer is not in a vimoi diff session", "diff", vim.log.levels.ERROR)
  end
  -- Resolve direction before rendering can move focus to a wait window.
  local to_target = (mode == "put" and requested_buf == session.source_buf)
    or (mode == "get" and requested_buf == session.target_buf)
  -- Every deferred stage belongs to this exact session, source, target, and
  -- rendering context. A later choice must never operate on newer buffer text.
  local source_path = vim.api.nvim_buf_get_name(session.source_buf)
  local target_path = vim.api.nvim_buf_get_name(session.target_buf)
  local source_text = util.buffer_text(session.source_buf)
  local target_text = util.buffer_text(session.target_buf)
  local display_generation = session.generation
  local context_generation = cli.context_generation
  local function check()
    if
      views.is_valid(session)
      and session.generation == display_generation
      and vim.api.nvim_buf_get_name(session.source_buf) == source_path
      and vim.api.nvim_buf_get_name(session.target_buf) == target_path
      and cli.context_generation == context_generation
      and util.buffer_text(session.source_buf) == source_text
      and util.buffer_text(session.target_buf) == target_text
    then
      return true
    end
    if not views.is_valid(session) then
      views.close(session)
    end
    util.notify("session, buffers, or rendering context changed; merge cancelled", "diff", vim.log.levels.WARN)
    return false
  end
  local function report_error(message)
    return util.notify(
      "cannot " .. mode .. (all and " all hunks: " or " this hunk: ") .. message,
      "diff",
      vim.log.levels.ERROR
    )
  end
  local trace, schedule_render = sessions.rebuild(session.source_buf)
  if not trace then
    if schedule_render then
      local state = sessions.get(session.source_buf)
      if state.check then
        state.check(state.skeleton == nil)
      end
    end
    local completed, rendered, render_error = wait_for_render(session)
    if not completed then
      return
    end
    if not rendered then
      return report_error(tostring(render_error))
    end
    trace = rendered
  end
  if not check() then
    return
  end
  local refreshed, refresh_error = views.refresh(session, trace)
  if not refreshed then
    return report_error(tostring(refresh_error))
  end
  local hunks = session.hunks
  if not all then
    local hunk = native_diff.hunk_at(session, requested_buf, requested_line)
    if not hunk then
      return report_error("cursor is not on a diff hunk")
    end
    hunks = { hunk }
  end
  if to_target then
    local edits, updated
    if all then
      updated = trace.output
      edits = buffer_edits.diff(target_text, updated)
    else
      local hunk = hunks[1]
      local rendered_start, rendered_end = source_map.line_range(
        trace,
        "output",
        hunk.rendered_start_line - (hunk.rendered_line_count > 0 and 1 or 0),
        hunk.rendered_line_count
      )
      local target_start, target_end =
        util.line_range(target_text, util.line_starts(target_text), hunk.target_start_line, hunk.target_line_count)
      -- Copy rendered bytes rather than raw template source.
      local first, last, replacement = util.changed_bytes(
        target_text:sub(target_start + 1, target_end),
        trace.output:sub(rendered_start + 1, rendered_end)
      )
      local edit = { start_byte = target_start + first, end_byte = target_start + last, replacement = replacement }
      updated = target_text:sub(1, edit.start_byte) .. replacement .. target_text:sub(edit.end_byte + 1)
      edits = { edit }
    end
    buffer_edits.apply(session.target_buf, target_text, updated, edits)
    local refreshed_target, target_error = views.refresh(session, trace)
    if not refreshed_target then
      return report_error("target was updated, but refreshing the diff failed: " .. tostring(target_error))
    end
    util.notify(all and "copied rendered output into target" or "copied rendered hunk into target", "diff")
    if all then
      return { merged = #hunks, skipped = 0, reasons = {} }
    end
    return true
  end
  local result, merge_error, issues = require("vimoi.merge.apply").apply(session.source_buf, trace, target_text, {
    mode = merge_mode,
    hunks = not all and hunks or nil,
    view = session,
    check = check,
  })
  local report_mode = merge_mode == "interactive"
  if not result then
    if report_mode and issues and #issues > 0 then
      require("vimoi.editor.quickfix").show(session.source_buf, "diff", trace, issues)
    end
    return report_error(merge_error or "merge cancelled")
  end
  local updated, update_error = views.refresh(session, result.trace)
  if not updated then
    return report_error("source was updated, but refreshing the diff failed: " .. tostring(update_error))
  end
  util.notify(
    ("merged %d hunks; %d require manual editing"):format(result.merged, result.skipped),
    "diff",
    result.skipped > 0 and vim.log.levels.WARN or vim.log.levels.INFO
  )
  if report_mode then
    require("vimoi.editor.quickfix").show(session.source_buf, "diff", trace, result.reasons, result.edits)
  end
  if not all then
    return result.skipped == 0 or result.merged > 0
  end
  return { merged = result.merged, skipped = result.skipped, reasons = result.reasons }
end

---Put the current hunk into the peer window; rendering may be asynchronous; placement labels use modal input.
---@param opts? { mode?: VimoiMergeMode }
---@return boolean?
function M.put_hunk(opts)
  return util.async(merge, "put", opts)
end

---Get the peer hunk into the current window; rendering may be asynchronous; placement labels use modal input.
---@param opts? { mode?: VimoiMergeMode }
---@return boolean?
function M.get_hunk(opts)
  return util.async(merge, "get", opts)
end

---Put all hunks into the other window of the current diff.
---@param opts? { mode?: VimoiMergeMode }
---@return VimoiDiffResult?
function M.put_all(opts)
  return util.async(merge, "put", opts, true)
end

---Get all hunks from the other window of the current diff.
---@param opts? { mode?: VimoiMergeMode }
---@return VimoiDiffResult?
function M.get_all(opts)
  return util.async(merge, "get", opts, true)
end

return M
