local M = {}
local util = require("vimoi.core.util")

---@alias VimoiMergeMode "atomic"|"interactive"|"partial"

---@param mode VimoiMergeMode
function M.validate(mode)
  assert(
    mode == "atomic" or mode == "interactive" or mode == "partial",
    "merge mode must be 'atomic', 'interactive' or 'partial'"
  )
end

---@param trace VimoiSourceMapTrace
---@param choice VimoiMergeChoice
---@return VimoiMergeEdit[]
local function choice_candidates(trace, choice)
  local merge_plan = require("vimoi.merge.plan")
  local source_map = require("vimoi.render.source_map")
  local candidates = {}
  for _, edit in ipairs(choice.candidates) do
    local source, _, source_edits = merge_plan.apply_source_edits(trace, { edit })
    local predicted = source and source_map.rebuild_after_edits(trace, source, source_edits)
    local expected = trace.output:sub(1, edit.rendered_start_byte)
      .. edit.replacement
      .. trace.output:sub(edit.rendered_end_byte + 1)
    if predicted and predicted.output == expected then
      local row, col = source_map.byte_to_position(trace, "source", edit.start_byte)
      if edit.end_byte > edit.start_byte then
        edit.label = ("line %d:%d  replace %q with %q"):format(
          row + 1,
          col + 1,
          trace.source:sub(edit.start_byte + 1, edit.end_byte),
          edit.replacement
        )
      else
        local first, last = source_map.line_range(trace, "source", row, 1)
        local line = trace.source:sub(first + 1, last):gsub("\n$", "")
        edit.label = ("line %d:%d  %s▸%s"):format(row + 1, col + 1, line:sub(1, col), line:sub(col + 1))
      end
      candidates[#candidates + 1] = edit
    end
  end
  return candidates
end

---@class VimoiMergeOptions
---@field mode? VimoiMergeMode Defaults to interactive.
---@field hunks? VimoiDiffHunk[] Omit to merge the whole target.
---@field view? VimoiTemplateView Existing diff/preview to locate choice context.
---@field check? fun(): boolean Reject an operation invalidated while choosing.

---@class VimoiMergeResult
---@field trace VimoiSourceMapTrace Updated source and its predicted output.
---@field edits VimoiBufferEdit[] Applied source edits in old coordinates.
---@field merged integer Original hunks containing accepted edits.
---@field skipped integer Original hunks containing rejected edits.
---@field reasons VimoiSkippedHunk[]

---One implementation for re-add, single hunks and formatter output.
---All planning, choices and inference finish before the single source write.
---@param source integer
---@param trace VimoiSourceMapTrace
---@param target string
---@param opts? VimoiMergeOptions
---@return VimoiMergeResult? result
---@return string? error
---@return VimoiSkippedHunk[]? issues
function M.apply(source, trace, target, opts)
  opts = opts or {}
  local mode = opts.mode or "interactive"
  M.validate(mode)
  local source_map = require("vimoi.render.source_map")
  local merge_plan = require("vimoi.merge.plan")
  local hunks = opts.hunks or require("vimoi.compare.diff_hunks").compute(target, trace)
  local plan = merge_plan.plan(trace, target, hunks)
  local issues, edits = vim.list_extend({}, plan.skipped), vim.list_extend({}, plan.edits)
  local function valid()
    if opts.check and not opts.check() then
      return false
    end
    return vim.api.nvim_buf_is_loaded(source) and util.buffer_text(source) == trace.source
  end
  if not valid() then
    return nil, "source or rendering context changed; merge cancelled"
  end
  if mode == "atomic" then
    for _, choice in ipairs(plan.choices) do
      issues[#issues + 1] = { hunk = choice.hunk, reason = "edit has ambiguous source placement" }
    end
    if #issues > 0 then
      return nil,
        ("%d %s cannot be merged; source unchanged. %s"):format(
          #issues,
          #issues == 1 and "edit" or "edits",
          issues[1].reason or "edit cannot map to static source"
        ),
        issues
    end
  else
    for _, choice in ipairs(plan.choices) do
      local candidates = choice_candidates(trace, choice)
      local item = #candidates == 1 and candidates[1] or nil
      local reason = #candidates == 0 and "no static placement produces the requested result"
        or "edit has ambiguous source placement"
      if #candidates > 1 and mode == "interactive" then
        local view = opts.view
        if view and require("vimoi.compare").is_valid(view) then
          local target_line =
            math.max(1, math.min(choice.hunk.target_start_line, vim.api.nvim_buf_line_count(view.target_buf)))
          vim.api.nvim_win_set_cursor(view.target_win, { target_line, 0 })
          vim.api.nvim_win_call(view.target_win, function()
            vim.cmd.normal({ "zv", bang = true })
          end)
        end
        local source_end = #trace.source - (trace.source:sub(-1) == "\n" and 1 or 0)
        local row, col = source_map.byte_to_position(trace, "source", math.min(candidates[1].start_byte, source_end))
        local win = view and require("vimoi.compare").is_valid(view) and view.source_win or vim.fn.bufwinid(source)
        if win ~= -1 then
          vim.api.nvim_set_current_win(win)
        else
          vim.api.nvim_set_current_buf(source)
        end
        vim.api.nvim_win_set_cursor(0, { row + 1, col })
        vim.cmd.normal({ "zv", bang = true })
        item = util.await(function(done)
          vim.ui.select(candidates, {
            prompt = "Choose where to insert the target hunk in the chezmoi template:",
            format_item = function(candidate)
              return candidate.label
            end,
          }, done)
        end)
        if not valid() then
          return nil, "source or rendering context changed; merge cancelled"
        end
        reason = "insertion choice cancelled"
      end
      if item then
        edits[#edits + 1] = item
      else
        issues[#issues + 1] = { hunk = choice.hunk, reason = reason }
      end
    end
  end
  local candidate, err, source_edits = merge_plan.apply_source_edits(trace, edits)
  if not candidate then
    return nil, err, issues
  end
  local predicted
  predicted, err = source_map.rebuild_after_edits(trace, candidate, source_edits)
  if not predicted then
    return nil, "cannot infer static edit: " .. tostring(err), issues
  end
  if mode == "atomic" and not opts.hunks and predicted.output ~= target then
    return nil, "re-added output does not match the requested edit", issues
  end
  if not valid() then
    return nil, "source or rendering context changed; merge cancelled"
  end
  if #source_edits > 0 then
    require("vimoi.core.buffer_edits").apply(source, trace.source, candidate, source_edits)
  end
  local merged, skipped = {}, {}
  for _, edit in ipairs(edits) do
    merged[edit.hunk.id] = true
  end
  for _, issue in ipairs(issues) do
    skipped[issue.hunk.id] = true
  end
  return {
    trace = predicted,
    edits = source_edits,
    merged = vim.tbl_count(merged),
    skipped = vim.tbl_count(skipped),
    reasons = issues,
  }
end

return M
