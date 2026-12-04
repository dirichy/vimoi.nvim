local M = {}
local api = vim.api
local source_map = require("vimoi.render.source_map")

---Convert protocol characters to bytes, rejecting positions beyond the snapshot.
---@param map VimoiSourceMap
---@param buf integer
---@param side "source"|"output"
---@param position lsp.Position
---@param encoding string
---@return integer?
function M.to_byte(map, buf, side, position, encoding)
  if position.line < 0 or position.character < 0 then
    return
  end
  local first = source_map.position_to_byte(map, side, position.line)
  if not first then
    return
  end
  local line = api.nvim_buf_get_lines(buf, position.line, position.line + 1, false)[1] or ""
  if position.character > vim.str_utfindex(line, encoding, #line, false) then
    return
  end
  return first + vim.str_byteindex(line, encoding, position.character, false)
end

---@param map VimoiSourceMap
---@param buf integer
---@param side "source"|"output"
---@param byte integer
---@param encoding string
---@return lsp.Position
function M.from_byte(map, buf, side, byte, encoding)
  local row, col = source_map.byte_to_position(map, side, byte)
  local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  return { line = row, character = vim.str_utfindex(line, encoding, col, false) }
end

---Source cursor to first rendered literal; completion can opt into its end anchor.
---@param map VimoiSourceMap
---@param row integer Zero-based source row.
---@param col integer Byte column.
---@param anchor? boolean
---@return integer? output_byte
---@return integer? first Source fragment start.
---@return integer? last Source fragment end.
---@return integer? rendered Output fragment start.
function M.output_byte(map, row, col, anchor)
  local byte = source_map.position_to_byte(map, "source", row, col)
  if not byte then
    return
  end
  if not anchor then
    local first, _, literal = source_map.first_output_span(map, byte)
    return literal and first or nil
  end
  local first, last, rendered
  for a, b, out in source_map.first_text_outputs(map, math.max(0, byte - 1), byte + 1) do
    if a <= byte and byte <= b then
      first, last, rendered = a, b, out
    end
  end
  if rendered then
    return rendered + byte - first, first, last, rendered
  end
end

---Project an output byte range. Approximate mode includes generated tag ranges;
---exact mode requires continuous literal text in both source and output.
---@param map VimoiSourceMap
---@param first integer
---@param last integer Exclusive.
---@param approximate? boolean
---@return integer? source_first
---@return integer? source_last
---@return boolean? generated
function M.project(map, first, last, approximate)
  if first < 0 or last < first or last > map.output_size then
    return
  end
  local source_first, source_last, covered, generated = nil, nil, first, false
  for region in source_map.regions(map, first, last) do
    local a, b = region.output_range.start_byte, region.output_range.end_byte
    local overlaps = first < b and last > a
      or (first == last and first >= a and (first < b or first == map.output_size and first == b and a < b))
    if overlaps then
      if region.kind == "ambiguous" then
        if not approximate then
          return
        end
      else
        local start_byte, end_byte = region.source.start_byte, region.source.end_byte
        if region.kind == "static" or region.kind == "repeated" then
          start_byte = start_byte + math.max(first - a, 0)
          end_byte = region.source.start_byte + math.min(last - a, b - a)
        elseif not approximate then
          return
        else
          generated = true
        end
        if not approximate and (a > covered or source_last and start_byte ~= source_last) then
          return
        end
        covered = math.max(covered, math.min(last, b))
        source_first = math.min(source_first or start_byte, start_byte)
        source_last = math.max(source_last or end_byte, end_byte)
      end
    end
  end
  if approximate or covered == last then
    return source_first, source_last, generated
  end
end

---Map a source protocol range only when both sides describe the same literal text.
---@param map VimoiSourceMap
---@param source integer
---@param range lsp.Range
---@param encoding string
---@return integer? first Output byte.
---@return integer? last Output byte.
function M.output_range(map, source, range, encoding)
  local first = M.to_byte(map, source, "source", range.start, encoding)
  local last = M.to_byte(map, source, "source", range["end"], encoding)
  if not first or not last then
    return
  end
  local sr, sc = source_map.byte_to_position(map, "source", first)
  local er, ec = source_map.byte_to_position(map, "source", last)
  local a, b = M.output_byte(map, sr, sc, true), M.output_byte(map, er, ec, true)
  if a and b then
    local mapped_first, mapped_last = M.project(map, a, b)
    if first == mapped_first and last == mapped_last then
      return a, b
    end
  end
end

return M
