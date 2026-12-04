local M = {}
local api = vim.api
local sessions = require("vimoi.render")
local positions = require("vimoi.editor.lsp_position")
local util = require("vimoi.core.util")
local cli = require("vimoi.core.cli")
-- One in-flight server command owns its client's temporary applyEdit handler.
local commands = setmetatable({}, { __mode = "k" })

-- Cache equality, never positions or text: each result still uses the current map.
---@type table<integer, { source: integer, output: integer, map?: VimoiOutputMap, version: table, equal: boolean }>
local targets = {}

---@param path string
---@return table?
local function disk_version(path)
  local stat = vim.uv.fs_stat(path)
  return stat and { stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime } or nil
end

---@param buf integer
---@param source integer
---@param output integer
---@param map? VimoiOutputMap
---@param rendered boolean
---@return boolean
local function same_target(buf, source, output, map, rendered)
  local path = api.nvim_buf_get_name(buf)
  local version = {
    path = path,
    tick = api.nvim_buf_get_changedtick(buf),
    eol = vim.bo[buf].endofline,
    source_path = api.nvim_buf_get_name(source),
    source_tick = api.nvim_buf_get_changedtick(source),
    source_eol = vim.bo[source].endofline,
    output_tick = api.nvim_buf_get_changedtick(output),
    output_eol = vim.bo[output].endofline,
    context = cli.context_generation,
    rendered = rendered,
    disk = not rendered and disk_version(path) or nil,
  }
  local cached = targets[buf]
  if
    cached
    and cached.source == source
    and cached.output == output
    and cached.map == map
    and vim.deep_equal(cached.version, version)
  then
    return cached.equal
  end
  local text = util.buffer_text(buf)
  -- A loaded target can be dirty or stale. Both it and disk must agree with output.
  local equal = (rendered or util.read_file(path) == text) and util.buffer_text(output) == text
  if not rendered and not vim.deep_equal(version.disk, disk_version(path)) then
    return false -- A concurrent disk edit cannot establish a reusable comparison.
  end
  targets[buf] = { source = source, output = output, map = map, version = version, equal = equal }
  return equal
end

local group = api.nvim_create_augroup("vimoi-lsp-targets", { clear = true })
api.nvim_create_autocmd({ "BufUnload", "BufFilePost" }, {
  group = group,
  callback = function(args)
    for buf, cached in pairs(targets) do
      if buf == args.buf or cached.source == args.buf or cached.output == args.buf then
        targets[buf] = nil
      end
    end
  end,
})
api.nvim_create_autocmd("User", {
  group = group,
  pattern = "VimoiCacheInvalidated",
  callback = function()
    targets = {}
  end,
})

---@class VimoiLspRequest
---@field source integer
---@field output integer
---@field map VimoiOutputMap
---@field byte integer Output cursor byte.
---@field cursor integer[]
---@field win integer
---@field tick integer
---@field background? boolean
---@field origin? integer Buffer displayed by the request window.
---@field cancelled? boolean
---@field cancel_location? function Stop waiting for a destination render.

---@param opts? { silent?: boolean }
---@param message string
function M.report(opts, message)
  if not opts or not opts.silent then
    require("vimoi.core.util").notify(message, "LSP", vim.log.levels.INFO)
  end
end

---@param opts? { silent?: boolean, bufnr?: integer }
---@param document? boolean Document-wide queries do not need a literal cursor.
---@return VimoiLspRequest?
function M.snapshot(opts, document)
  local source, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local target = opts and opts.bufnr
  local background = target ~= nil and target ~= 0 and target ~= source
  if background then
    source = assert(target)
    local visible = vim.fn.bufwinid(source)
    if visible >= 0 then
      win = visible
    end
  end
  if vim.bo[source].filetype ~= "gotmpl" then
    M.report(opts, "host LSP requires a gotmpl source buffer")
    return
  end
  if not sessions.rebuild(source) then
    M.report(opts, "no current rendered output; wait for template checks or open preview")
    return
  end
  local state = sessions.get(source)
  local map = assert(state.map)
  local cursor = api.nvim_win_get_cursor(win)
  local byte = document and 0 or positions.output_byte(map, cursor[1] - 1, cursor[2])
  if not byte then
    M.report(opts, "cursor has no literal rendered position")
    return
  end
  return {
    source = source,
    output = state.buf,
    map = map,
    byte = byte,
    cursor = cursor,
    win = win,
    tick = api.nvim_buf_get_changedtick(state.buf),
    background = background or false,
    origin = api.nvim_win_get_buf(win),
  }
end

---@param request VimoiLspRequest
---@param cursor? boolean Require the original window and cursor.
---@return boolean
function M.current(request, cursor)
  return not request.cancelled
    and sessions.is_current(request.source, request.map)
    and api.nvim_buf_is_loaded(request.output)
    and api.nvim_buf_get_changedtick(request.output) == request.tick
    and (
      not cursor
      or request.background and api.nvim_win_is_valid(request.win) and api.nvim_win_get_buf(request.win) == request.origin and vim.deep_equal(
        api.nvim_win_get_cursor(request.win),
        request.cursor
      )
      or api.nvim_get_current_win() == request.win
        and api.nvim_get_current_buf() == request.source
        and vim.deep_equal(api.nvim_win_get_cursor(request.win), request.cursor)
    )
end

---@class VimoiLspParams
---@field textDocument lsp.TextDocumentIdentifier
---@field position? lsp.Position
---@field context? table
---@field range? lsp.Range
---@field newName? string

---@param request VimoiLspRequest
---@param client vim.lsp.Client
---@return VimoiLspParams
function M.params(request, client)
  return {
    textDocument = { uri = vim.uri_from_bufnr(request.output) },
    position = positions.from_byte(request.map, request.output, "output", request.byte, client.offset_encoding),
  }
end

---Mapped results use UTF-8 so native handlers can consume source byte columns.
---@param request { source: integer, output: integer, map: VimoiOutputMap }
---@param range lsp.Range
---@param encoding string
---@return lsp.Range?
function M.range(request, range, encoding)
  local first = positions.to_byte(request.map, request.output, "output", range.start, encoding)
  local last = positions.to_byte(request.map, request.output, "output", range["end"], encoding)
  if not first or not last then
    return
  end
  first, last = positions.project(request.map, first, last)
  if first and last then
    return {
      start = positions.from_byte(request.map, request.source, "source", first, "utf-8"),
      ["end"] = positions.from_byte(request.map, request.source, "source", last, "utf-8"),
    }
  end
end

---@class VimoiLspLocation: lsp.Location
---@field bufnr? integer
---@field name? string

---Find managed destinations without rescanning the source tree on every miss.
local function destination(uri)
  local buf = vim.uri_to_bufnr(uri)
  local source = vim.b[buf].vimoi_output_source
  if source and api.nvim_buf_is_loaded(source) then
    return buf, source, true
  end
  if uri:sub(1, 7) == "file://" and cli.source_root then
    local path = vim.uri_to_fname(uri)
    if not vim.fs.relpath(cli.source_root, path) then
      local counterpart = cli.counterpart_path(path, { lookup = "cached" })
      if counterpart and counterpart ~= "" then
        return buf, vim.fn.bufadd(counterpart), false
      end
    end
  end
  return buf
end

---@param request VimoiLspRequest
---@param item lsp.Location|lsp.LocationLink
---@param encoding string
---@return VimoiLspLocation?
local function location(request, item, encoding)
  local uri = item.uri or item.targetUri
  local range = item.range or item.targetSelectionRange
  if uri == vim.uri_from_bufnr(request.output) then
    local mapped = M.range(request, assert(range), encoding)
    return mapped and { uri = vim.uri_from_bufnr(request.source), range = mapped, bufnr = request.source } or nil
  end
  -- Convert external positions too: all aggregated results share UTF-8 encoding.
  local buf, source, rendered = destination(uri)
  vim.fn.bufload(buf)
  local function convert(pos)
    local line = api.nvim_buf_get_lines(buf, pos.line, pos.line + 1, false)[1] or ""
    return {
      line = pos.line,
      character = vim.str_byteindex(line, encoding, pos.character, false),
    }
  end
  local result = { uri = uri, range = { start = convert(range.start), ["end"] = convert(range["end"]) } }
  if not source or not api.nvim_buf_is_loaded(source) then
    return result
  end
  if rendered or require("vimoi.core.source").is_template(api.nvim_buf_get_name(source)) then
    local state = sessions.get(source)
    if
      state.map
      and sessions.is_current(source, state.map)
      and (not rendered or state.buf == buf)
      and same_target(buf, source, state.buf, state.map, rendered == true)
    then
      local mapped = M.range({ source = source, output = state.buf, map = state.map }, range, encoding)
      if mapped then
        return { uri = vim.uri_from_bufnr(source), range = mapped, bufnr = source }
      end
    end
  elseif same_target(buf, source, source, nil, false) then
    result.uri, result.bufnr = vim.uri_from_bufnr(source), source
  end
  return result
end

---@class VimoiLspDestination
---@field location lsp.Location|lsp.LocationLink
---@field encoding string
---@field name? string

---Prepare each destination once, then map the whole list against current text.
---Rendering stays with the shared session; no navigation-specific render cache.
---@param request VimoiLspRequest
---@param entries VimoiLspDestination[]
---@return VimoiLspLocation[]
function M.locations(request, entries)
  local prepared = { [request.source] = true }
  for _, entry in ipairs(entries) do
    local _, source, rendered = destination(entry.location.uri or entry.location.targetUri)
    if source and not prepared[source] then
      prepared[source] = true
      vim.fn.bufload(source)
      if rendered or require("vimoi.core.source").is_template(api.nvim_buf_get_name(source)) then
        local state = sessions.get(source)
        if not state.map or not sessions.is_current(source, state.map) then
          util.await(function(done)
            local stop
            local unload
            local finished = false
            local function finish()
              if finished then
                return
              end
              finished = true
              request.cancel_location = nil
              if unload then
                api.nvim_del_autocmd(unload)
                unload = nil
              end
              if stop then
                stop()
              end
              done()
            end
            unload = api.nvim_create_autocmd("BufUnload", {
              buffer = source,
              callback = function()
                if unload then
                  api.nvim_del_autocmd(unload)
                  unload = nil
                end
                vim.schedule(finish)
              end,
            })
            stop = sessions.register(source, finish, { once = true })
            request.cancel_location = finish
          end)
        end
      end
    end
    if not M.current(request, true) then
      return {}
    end
  end
  local result = {}
  for _, entry in ipairs(entries) do
    local mapped = location(request, entry.location, entry.encoding)
    if mapped then
      mapped.name = entry.name
      result[#result + 1] = mapped
    end
  end
  return result
end

---Use the same atomic rendered-output write-back as formatting and diff.
---@param request VimoiLspRequest
---@param edit lsp.WorkspaceEdit
---@param encoding string
---@return boolean? changed
---@return string? error
function M.apply_edit(request, edit, encoding)
  if not M.current(request) then
    return nil, "source or rendering context changed; edit cancelled"
  end
  local uri, edits = vim.uri_from_bufnr(request.output), {}
  for target, changes in pairs(edit.changes or {}) do
    if target ~= uri then
      return nil, "workspace edit changes another file; no changes applied"
    end
    vim.list_extend(edits, changes)
  end
  for _, change in ipairs(edit.documentChanges or {}) do
    if change.kind or not change.textDocument or change.textDocument.uri ~= uri then
      return nil, "workspace edit changes another file or file resource; no changes applied"
    end
    local version = change.textDocument.version
    if version and version ~= vim.NIL and version ~= vim.lsp.util.buf_versions[request.output] then
      return nil, "server returned an outdated document version"
    end
    vim.list_extend(edits, change.edits)
  end
  if #edits == 0 then
    return false
  end
  -- Validate all ranges before native apply_text_edits can clamp bad positions.
  local intervals = {}
  for _, item in ipairs(edits) do
    local first = positions.to_byte(request.map, request.output, "output", item.range.start, encoding)
    local last = positions.to_byte(request.map, request.output, "output", item.range["end"], encoding)
    if not first or not last or first > last then
      return nil, "server returned an invalid edit range"
    end
    intervals[#intervals + 1] = { first, last }
  end
  table.sort(intervals, function(a, b)
    return a[1] < b[1]
  end)
  for index = 2, #intervals do
    if intervals[index][1] < intervals[index - 1][2] then
      return nil, "server returned overlapping edits"
    end
  end
  return sessions.edit_output(request.source, request.map, function(output)
    vim.lsp.util.apply_text_edits(edits, output, encoding)
  end, { mode = "atomic" })
end

---@param request VimoiLspRequest
---@param client vim.lsp.Client
---@param command lsp.Command
---@param opts? VimoiLspOptions
function M.execute_command(request, client, command, opts)
  if not M.current(request, true) then
    return
  end
  local supported = client.server_capabilities.executeCommandProvider
  if not supported or not vim.tbl_contains(supported.commands or {}, command.command) then
    M.report(opts, "server does not support command: " .. command.command)
    return
  end
  if commands[client] then
    M.report(opts, "a host LSP command is already running for this client")
    return
  end
  local previous = client.handlers["workspace/applyEdit"]
  local fallback = previous or vim.lsp.handlers["workspace/applyEdit"]
  local uri = vim.uri_from_bufnr(request.output)
  local function apply(err, params, ctx, config)
    local edit = params and params.edit
    local own = edit and edit.changes and edit.changes[uri] ~= nil
    for _, change in ipairs(edit and edit.documentChanges or {}) do
      own = own
        or change.textDocument and change.textDocument.uri == uri
        or change.uri == uri
        or change.oldUri == uri
        or change.newUri == uri
    end
    if not own then
      return fallback(err, params, ctx, config)
    end
    if err then
      return { applied = false, failureReason = err.message }
    end
    local ok, changed, reason = pcall(M.apply_edit, request, edit, client.offset_encoding)
    if not ok then
      return { applied = false, failureReason = tostring(changed) }
    end
    return { applied = changed ~= nil, failureReason = reason }
  end
  local function finish(err)
    if client.handlers["workspace/applyEdit"] == apply then
      client.handlers["workspace/applyEdit"] = previous
    end
    commands[client] = nil
    if err then
      M.report(opts, err.message)
    end
  end
  commands[client] = request
  client.handlers["workspace/applyEdit"] = apply
  local ok, accepted = pcall(client.request, client, "workspace/executeCommand", {
    command = command.command,
    arguments = command.arguments,
  }, finish, request.output)
  if not ok or not accepted then
    finish({ message = ok and "command request was rejected" or tostring(accepted) })
  end
end

return M
