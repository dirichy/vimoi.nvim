local M = {}
local util = require("vimoi.core.util")

---Show unresolved edits in source, translating old positions after a partial write-back.
---Only clear a successful operation's own current list; preserve other tools' lists.
---@param source integer
---@param operation string
---@param trace? VimoiSourceMapTrace
---@param issues? VimoiSkippedHunk[]
---@param edits? VimoiBufferEdit[] Applied edits in the old source coordinates.
function M.show(source, operation, trace, issues, edits)
  if not issues or #issues == 0 then
    local current = vim.fn.getqflist({ context = 0 })
    local context = current.context
    if type(context) == "table" and context.vimoi == operation and context.source == source then
      vim.fn.setqflist({}, "r", { items = {} })
      vim.cmd.cwindow()
    end
    return
  end
  assert(trace)
  local text = util.buffer_text(source)
  local starts = util.line_starts(text)
  local last_byte = math.max(0, #text - (text:sub(-1) == "\n" and 1 or 0))
  local function position(byte)
    local delta = 0
    for _, edit in ipairs(edits or {}) do
      if edit.end_byte <= byte then
        delta = delta + #edit.replacement - (edit.end_byte - edit.start_byte)
      elseif edit.start_byte < byte then
        byte = edit.start_byte
        break
      else
        break
      end
    end
    return util.byte_to_position(text, math.min(math.max(byte + delta, 0), last_byte), starts)
  end
  local items, seen = {}, {}
  for _, issue in ipairs(issues) do
    local ranges = #issue.hunk.display_ranges > 0 and issue.hunk.display_ranges or issue.hunk.source_ranges
    if #ranges == 0 then
      local renderer = require("vimoi.render.source_map")
      local first = renderer.line_range(
        trace,
        "output",
        issue.hunk.rendered_start_line - (issue.hunk.rendered_line_count > 0 and 1 or 0),
        issue.hunk.rendered_line_count
      )
      local byte = renderer.approximate_source_position(trace, first)
      ranges = { { start_byte = byte, end_byte = byte, kind = "ambiguous" } }
    end
    local nonstatic = vim.tbl_filter(function(range)
      return range.kind ~= "static"
    end, ranges)
    for _, range in ipairs(#nonstatic > 0 and nonstatic or ranges) do
      local row, col = position(range.start_byte)
      local end_row, end_col = position(range.end_byte)
      local reason = issue.reason or "edit cannot map to static source"
      local key = table.concat({ row, col, end_row, end_col, reason }, ":")
      if not seen[key] then
        seen[key] = true
        items[#items + 1] = {
          bufnr = source,
          lnum = row + 1,
          col = col + 1,
          end_lnum = end_row + 1,
          end_col = end_col + 1,
          type = "W",
          text = reason,
        }
      end
    end
  end
  table.sort(items, function(a, b)
    return a.lnum < b.lnum or (a.lnum == b.lnum and a.col < b.col)
  end)
  vim.fn.setqflist({}, " ", {
    title = "Vimoi " .. operation,
    context = { vimoi = operation, source = source },
    items = items,
  })
  vim.cmd.copen()
end

return M
