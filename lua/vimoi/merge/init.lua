-- Put/get hunks and re-add target changes to ordinary or template sources.
local M = {}
local util = require("vimoi.core.util")
local job = require("vimoi.core.job")
local cli = require("vimoi.core.cli")
local source_files = require("vimoi.core.source")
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
      pattern = "VimoiViewClosed",
      callback = function(args)
        if args.data.source_win ~= view.source_win or args.data.target_win ~= view.target_win then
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

---@param mode "put"|"get"|"readd"
local function merge(mode, opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  local merge_mode = opts.mode or "interactive"
  require("vimoi.merge.apply").validate(merge_mode)
  local requested_buf = vim.api.nvim_get_current_buf()
  local requested_line = vim.api.nvim_win_get_cursor(0)[1]
  local session = views.current()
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
  local context_generation = cli.context_generation
  local function check()
    if
      views.is_valid(session)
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
      "cannot " .. ({ put = "put this hunk: ", get = "get this hunk: ", readd = "re-add template: " })[mode] .. message,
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
  if mode ~= "readd" then
    local hunk = native_diff.hunk_at(session, requested_buf, requested_line)
    if not hunk then
      return report_error("cursor is not on a diff hunk")
    end
    hunks = { hunk }
  end
  if to_target then
    local hunk = hunks[1]
    local rendered_start, rendered_end = source_map.line_range(
      trace,
      "output",
      hunk.rendered_start_line - (hunk.rendered_line_count > 0 and 1 or 0),
      hunk.rendered_line_count
    )
    local target_start, target_end =
      util.line_range(target_text, util.line_starts(target_text), hunk.target_start_line, hunk.target_line_count)
    -- Native diff copies source lines, which contain template actions. Copy
    -- this hunk's rendered bytes instead, narrowing the write to changed bytes.
    local first, last, replacement = util.changed_bytes(
      target_text:sub(target_start + 1, target_end),
      trace.output:sub(rendered_start + 1, rendered_end)
    )
    local edit = {
      start_byte = target_start + first,
      end_byte = target_start + last,
      replacement = replacement,
    }
    local updated = target_text:sub(1, edit.start_byte) .. replacement .. target_text:sub(edit.end_byte + 1)
    buffer_edits.apply(session.target_buf, target_text, updated, { edit })
    local refreshed_target, target_error = views.refresh(session, trace)
    if not refreshed_target then
      return report_error("target was updated, but refreshing the diff failed: " .. tostring(target_error))
    end
    util.notify("copied rendered hunk into target", "diff")
    return true
  end
  local result, merge_error, issues = require("vimoi.merge.apply").apply(session.source_buf, trace, target_text, {
    mode = merge_mode,
    hunks = mode ~= "readd" and hunks or nil,
    view = session,
    check = check,
  })
  local report_mode = merge_mode == "interactive"
  if not result then
    if report_mode and issues and #issues > 0 then
      require("vimoi.editor.quickfix").show(session.source_buf, "re-add", trace, issues)
    end
    return report_error(merge_error or "merge cancelled")
  end
  local updated, update_error = views.refresh(session, result.trace)
  if not updated then
    return report_error("source was updated, but refreshing the diff failed: " .. tostring(update_error))
  end
  util.notify(
    ("%s %d hunks; %d require manual editing"):format(
      mode == "readd" and "re-added" or "merged",
      result.merged,
      result.skipped
    ),
    "diff",
    result.skipped > 0 and vim.log.levels.WARN or vim.log.levels.INFO
  )
  if report_mode then
    require("vimoi.editor.quickfix").show(session.source_buf, "re-add", trace, result.reasons, result.edits)
  end
  if mode ~= "readd" then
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

---@param path? string Source or target path; defaults to the current buffer/session.
---@param opts? { mode?: VimoiMergeMode }
---@return VimoiReAddResult?
function M.readd(path, opts)
  opts = vim.tbl_extend("force", require("vimoi").config.readd, opts or {})
  require("vimoi.merge.apply").validate(opts.mode)
  local session = views.current()
  if path and session then
    path = util.normalize_path(path)
    if
      path ~= vim.api.nvim_buf_get_name(session.source_buf) and path ~= vim.api.nvim_buf_get_name(session.target_buf)
    then
      session = nil
    end
  end
  if session and not session.preview then
    return util.async(merge, "readd", opts)
  end
  local source, target, resolve_error =
    cli.resolve_paths(session and vim.api.nvim_buf_get_name(session.source_buf) or path or vim.api.nvim_buf_get_name(0))
  if not source then
    return util.notify(assert(resolve_error), "re-add", vim.log.levels.ERROR)
  end
  if source_files.is_template(source) then
    if require("vimoi.compare").open({ source = source, target = target }) then
      return util.async(merge, "readd", opts)
    end
    return
  end

  -- These source files encode an operation or ciphertext, not the target's text.
  local name = vim.fs.basename(source):gsub("^create_", "")
  if
    source_files.path_kind(source) == "symlink_target"
    or name:match("^encrypted_")
    or name:match("^modify_")
    or name:match("^run_")
  then
    return util.notify(
      "re-add supports ordinary text files and templates; this source type needs manual editing",
      "re-add",
      vim.log.levels.ERROR
    )
  end
  local buffers = {}
  for _, filename in ipairs({ source, target }) do
    -- bufadd uses an exact name and retains existing unsaved buffer contents.
    local buf = vim.fn.bufadd(filename)
    if not vim.api.nvim_buf_is_loaded(buf) then
      local stat = vim.uv.fs_stat(filename)
      if not stat or stat.type ~= "file" or not vim.uv.fs_access(filename, "R") then
        return util.notify("cannot read file: " .. filename, "re-add", vim.log.levels.ERROR)
      end
      vim.fn.bufload(buf)
    end
    if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
      return util.notify("cannot load a file buffer: " .. filename, "re-add", vim.log.levels.ERROR)
    end
    buffers[#buffers + 1] = buf
  end
  local source_buf, target_buf = buffers[1], buffers[2]
  if not vim.bo[source_buf].modifiable then
    return util.notify("source buffer is not modifiable", "re-add", vim.log.levels.ERROR)
  end
  require("vimoi.compare").open({ source = source, target = target })
  local source_text, target_text = util.buffer_text(source_buf), util.buffer_text(target_buf)
  local edits = buffer_edits.diff(source_text, target_text)
  if #edits > 0 then
    buffer_edits.apply(source_buf, source_text, target_text, edits)
    vim.cmd("diffupdate")
  end
  util.notify(("re-added %d hunks to source buffer; write the source to save"):format(#edits), "re-add")
  if opts.mode == "interactive" then
    require("vimoi.editor.quickfix").show(source_buf, "re-add")
  end
  return { merged = #edits, skipped = 0, reasons = {} }
end

return M
