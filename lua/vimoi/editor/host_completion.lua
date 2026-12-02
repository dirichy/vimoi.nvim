local M = {}
local api = vim.api
local sessions = require("vimoi.render")
local source_map = require("vimoi.render.source_map")
local util = require("vimoi.core.util")

---@class VimoiHostCompletionSnapshot
---@field source integer
---@field output integer
---@field map VimoiOutputMap
---@field tick integer Output version.
---@field cursor integer[] Source cursor at request time.

---@class VimoiHostCompletion
---@field source integer
---@field output integer
---@field valid fun(): boolean Snapshot identity survives blink's item deep copies.
---@field prepare fun(item: lsp.CompletionItem): lsp.TextEdit?, string? Check only the accepted item.
---@field client integer
---@field raw lsp.CompletionItem Original output item for resolve.
---@field rejected? boolean

---@param request VimoiHostCompletionSnapshot
---@return boolean
local function current(request)
  return api.nvim_get_current_buf() == request.source
    and sessions.is_current(request.source, request.map)
    and api.nvim_buf_get_changedtick(request.output) == request.tick
    and vim.deep_equal(api.nvim_win_get_cursor(0), request.cursor)
end

local function restricted(item)
  return item.command ~= nil or (item.additionalTextEdits ~= nil and #item.additionalTextEdits > 0)
end

-- Snippet engines own expansion. Keep ordinary tabstops/placeholders, but reject
-- snippets whose initial expansion needs template escaping or runtime variables.
local function snippet_text(text)
  -- TODO: Private Neovim API: depends on parse(), NodeType and AST tostring().
  -- Keep snippet support; if this API changes or limits supported syntax, replace
  -- this inspection with our own parser or another implementation (e.g. LuaSnip's).
  -- Expansion must still use blink's configured snippet engine.
  local grammar = vim.lsp._snippet_grammar
  local ok, tree = pcall(grammar.parse, text)
  if not ok then
    return
  end
  local function safe(node)
    if node.type == grammar.NodeType.Variable or node.type == grammar.NodeType.Choice then
      return false
    end
    if node.type == grammar.NodeType.Placeholder then
      return safe(node.data.value)
    end
    for _, child in ipairs(node.data.children or {}) do
      if not safe(child) then
        return false
      end
    end
    return true
  end
  return safe(tree) and tostring(tree) or nil
end

---Request only through the static fragment selected by the source cursor.
---@param context VimoiBlinkContext
---@param callback fun(items: lsp.CompletionItem[], active: boolean)
---@return function? cancel
function M.complete(context, callback)
  local source = context.bufnr or api.nvim_get_current_buf()
  local position = context.cursor or api.nvim_win_get_cursor(0)
  local cursor = { position[1], position[2] }
  if not require("vimoi").config.completion.host or vim.bo[source].filetype ~= "gotmpl" then
    callback({}, false)
    return
  end
  local trace = sessions.rebuild(source)
  if not trace then
    callback({}, false)
    return
  end
  local state = sessions.get(source)
  local map, output = assert(state.map), state.buf
  local byte = source_map.position_to_byte(map, "source", cursor[1] - 1, cursor[2])
  local first, last, rendered
  if byte then
    -- Prefer a literal starting at the cursor; otherwise allow its end anchor.
    for start_byte, end_byte, output_byte in source_map.first_text_outputs(map, math.max(0, byte - 1), byte + 1) do
      if start_byte <= byte and byte <= end_byte then
        first, last, rendered = start_byte, end_byte, output_byte
      end
    end
  end
  if not rendered then
    callback({}, false)
    return
  end
  local clients = vim.lsp.get_clients({ bufnr = output, method = "textDocument/completion" })
  if #clients == 0 then
    callback({}, false)
    return
  end
  local by_id = {}
  for _, client in ipairs(clients) do
    by_id[client.id] = client
  end
  local output_byte = rendered + byte - first
  local row, col = source_map.byte_to_position(map, "output", output_byte)
  local line = api.nvim_buf_get_lines(output, row, row + 1, false)[1] or ""
  local request =
    { source = source, output = output, map = map, tick = api.nvim_buf_get_changedtick(output), cursor = cursor }
  local function output_position(pos, encoding)
    if pos.line ~= row or pos.character < 0 then
      return
    end
    if pos.character > vim.str_utfindex(line, encoding, #line, false) then
      return
    end
    local offset = vim.str_byteindex(line, encoding, pos.character, false)
    if offset > #line then
      return
    end
    return source_map.position_to_byte(map, "output", row, offset)
  end
  local function prepare(item)
    local edit = item.textEdit
    local range = edit.range
    local start_source = source_map.position_to_byte(map, "source", range.start.line, range.start.character)
    local end_source = source_map.position_to_byte(map, "source", range["end"].line, range["end"].character)
    if not start_source or not end_source or start_source < first or end_source > last or start_source > end_source then
      return nil, "completion edit left the source fragment"
    end
    local snippet = item.insertTextFormat == vim.lsp.protocol.InsertTextFormat.Snippet
    local expanded = edit.newText
    if snippet then
      expanded = snippet_text(expanded)
    end
    if not expanded then
      return nil, "completion snippet has unsupported syntax, variables or choices"
    end
    local scan_start, scan_end = math.max(first, start_source - 1), math.min(last, end_source + 1)
    local before = trace.source:sub(scan_start + 1, scan_end)
    local prefix, suffix = trace.source:sub(scan_start + 1, start_source), trace.source:sub(end_source + 1, scan_end)
    local after = prefix .. expanded .. suffix
    local escaped = util.escape_template_text(after, scan_end == last and last < map.source_size)
    if escaped == after then
      return edit
    end
    if snippet then
      return nil, "completion snippet requires template escaping"
    end
    local start_delta, end_delta, replacement = util.changed_bytes(before, escaped)
    local sr, sc = source_map.byte_to_position(map, "source", scan_start + start_delta)
    local er, ec = source_map.byte_to_position(map, "source", scan_start + end_delta)
    return {
      range = { start = { line = sr, character = sc }, ["end"] = { line = er, character = ec } },
      newText = replacement,
    }
  end
  local function convert(raw, defaults, client)
    if restricted(raw) then
      return
    end
    local item = vim.deepcopy(raw)
    for _, key in ipairs({ "insertTextFormat", "insertTextMode", "data" }) do
      if item[key] == nil then
        item[key] = defaults[key]
      end
    end
    local original = vim.deepcopy(item)
    local edit = item.textEdit
    if not edit then
      local range = defaults.editRange
      if not range then
        local word = vim.fn.matchstr(line:sub(1, col), [[\k*$]])
        local start = vim.str_utfindex(line, client.offset_encoding, col - #word, false)
        range = {
          start = { line = row, character = start },
          ["end"] = { line = row, character = vim.str_utfindex(line, client.offset_encoding, col, false) },
        }
      end
      edit = vim.tbl_extend(
        "force",
        range.replace and range or { range = range },
        { newText = item.textEditText or item.insertText or item.label }
      )
    end
    local function map_range(range)
      local start_byte, end_byte =
        output_position(range.start, client.offset_encoding), output_position(range["end"], client.offset_encoding)
      if
        not start_byte
        or not end_byte
        or start_byte > output_byte
        or end_byte < output_byte
        or start_byte < rendered
        or end_byte > rendered + last - first
      then
        return
      end
      local start_source, end_source = first + start_byte - rendered, first + end_byte - rendered
      local sr, sc = source_map.byte_to_position(map, "source", start_source)
      local er, ec = source_map.byte_to_position(map, "source", end_source)
      return { start = { line = sr, character = sc }, ["end"] = { line = er, character = ec } }
    end
    if edit.range then
      local range = map_range(edit.range)
      if not range then
        return
      end
      item.textEdit = { range = range, newText = edit.newText }
    else
      local insert, replace = map_range(edit.insert), map_range(edit.replace)
      if not insert or not replace then
        return
      end
      item.textEdit = { insert = insert, replace = replace, newText = edit.newText }
    end
    item.command, item.additionalTextEdits, item.commitCharacters = nil, nil, nil
    item.insertText, item.textEditText = nil, nil
    item.cursor_column = cursor[2]
    item._vimoi_host = {
      source = source,
      output = output,
      valid = function()
        return current(request)
      end,
      prepare = prepare,
      client = client.id,
      raw = original,
    }
    return item
  end
  return vim.lsp.buf_request_all(output, "textDocument/completion", function(client)
    local trigger = context.trigger
    local triggered = trigger
      and (trigger.kind == "trigger_character" or trigger.kind == 2)
      and vim.tbl_contains(client.server_capabilities.completionProvider.triggerCharacters or {}, trigger.character)
    return {
      textDocument = { uri = vim.uri_from_bufnr(output) },
      position = { line = row, character = vim.str_utfindex(line, client.offset_encoding, col, false) },
      context = {
        triggerKind = triggered and 2 or 1,
        triggerCharacter = triggered and trigger and trigger.character or nil,
      },
    }
  end, function(results)
    if not current(request) then
      callback({}, true)
      return
    end
    local items = {}
    local ids = vim.tbl_keys(by_id)
    table.sort(ids)
    for _, id in ipairs(ids) do
      local response = results[id]
      if response and not response.err and response.result then
        local result = response.result
        for _, raw in ipairs(result.items or result) do
          local item = convert(raw, result.itemDefaults or {}, by_id[id])
          if item then
            items[#items + 1] = item
          end
        end
      end
    end
    callback(items, true)
  end)
end

---Resolve documentation only; never let later edits/commands bypass filtering.
function M.resolve(item, callback)
  local request = item._vimoi_host
  local client = vim.lsp.get_client_by_id(request.client)
  if not client or not request.valid() or not client:supports_method("completionItem/resolve") then
    callback(item)
    return
  end
  local success, id = client:request("completionItem/resolve", request.raw, function(err, result)
    local resolved = vim.deepcopy(item)
    if not err and result then
      resolved.documentation, resolved.detail = result.documentation or item.documentation, result.detail or item.detail
      resolved._vimoi_host.rejected = restricted(result)
        or (result.textEdit ~= nil and not vim.deep_equal(result.textEdit, request.raw.textEdit))
    end
    callback(resolved)
  end, request.output)
  if not success then
    callback(item)
  end
  return function()
    if id then
      client:cancel_request(id)
    end
  end
end

function M.execute(item, callback, default_implementation)
  local request = item._vimoi_host
  if not request.rejected and request.valid() then
    local edit, err = request.prepare(item)
    if edit then
      local accepted = vim.tbl_extend("force", item, { textEdit = edit })
      default_implementation(nil, accepted)
    else
      util.notify(err, "completion", vim.log.levels.WARN)
    end
  end
  callback()
end

return M
