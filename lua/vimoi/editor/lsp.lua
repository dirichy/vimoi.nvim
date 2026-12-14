local M = {}
local api = vim.api
local host = require("vimoi.editor.host_lsp")
local positions = require("vimoi.editor.lsp_position")
local methods = {
  definition = "textDocument/definition",
  declaration = "textDocument/declaration",
  type_definition = "textDocument/typeDefinition",
  implementation = "textDocument/implementation",
  references = "textDocument/references",
  signature_help = "textDocument/signatureHelp",
  document_highlight = "textDocument/documentHighlight",
  document_symbol = "textDocument/documentSymbol",
  code_action = "textDocument/codeAction",
  rename = "textDocument/rename",
}
M.features = vim.tbl_keys(methods)
vim.list_extend(M.features, { "hover", "clear_references", "inlay_hint", "semantic_tokens" })
table.sort(M.features)

---@class VimoiLspOptions
---@field silent? boolean
---@field on_list? fun(list: { items: table[], title: string, context: table }) Native quickfix callback.
---@field filter? function
---@field apply? boolean Apply a single code action without selecting it.
---@field context? vim.lsp.buf.code_action.context
---@field bufnr? integer
---@field name? string
---@field loclist? boolean
---@field reuse_win? boolean
---@field range? { start: integer[], end: integer[] } Mark-indexed source positions, like native code_action.
---@field enable? boolean Persistent hints/tokens; defaults to true.

local function list_results(request, name, locations, opts)
  local seen, unique = {}, {}
  for _, location in ipairs(locations) do
    local key = vim.inspect(location)
    if not seen[key] then
      seen[key] = true
      unique[#unique + 1] = location
    end
  end
  if #unique == 0 then
    host.report(opts, "no " .. name .. " results available")
    return
  end
  local items = {}
  for _, location in ipairs(unique) do
    if location.bufnr then
      local first, last = location.range.start, location.range["end"]
      items[#items + 1] = {
        bufnr = location.bufnr,
        lnum = first.line + 1,
        col = first.character + 1,
        end_lnum = last.line + 1,
        end_col = last.character + 1,
        text = location.name or api.nvim_buf_get_lines(location.bufnr, first.line, first.line + 1, false)[1] or "",
      }
    else
      local item = vim.lsp.util.locations_to_items({ location }, "utf-8")[1]
      item.text = location.name or item.text
      items[#items + 1] = item
    end
  end
  local list = { items = items, title = "Vimoi " .. name, context = { bufnr = request.source, method = methods[name] } }
  local mode = require("vimoi").config.lsp[name]
  if opts.loclist ~= nil then
    mode = opts.loclist and "loclist" or "quickfix"
  end
  local function jump(index)
    local location, item = unique[index], items[index]
    if location.bufnr and api.nvim_buf_get_name(location.bufnr) == "" then
      vim.cmd("normal! m'")
      api.nvim_win_set_buf(0, location.bufnr)
      local row = math.min(item.lnum, api.nvim_buf_line_count(location.bufnr))
      local line = api.nvim_buf_get_lines(location.bufnr, row - 1, row, false)[1] or ""
      api.nvim_win_set_cursor(0, { row, math.min(item.col - 1, #line) })
    else
      vim.lsp.util.show_document(location, "utf-8", { focus = true, reuse_win = opts.reuse_win })
    end
  end
  if opts.on_list then
    opts.on_list(list)
  elseif mode == "select" then
    if #items == 1 then
      jump(1)
    else
      vim.ui.select(items, {
        prompt = list.title,
        format_item = function(item)
          local path = item.filename or api.nvim_buf_get_name(item.bufnr)
          path = path ~= "" and vim.fn.fnamemodify(path, ":~:.") or "[No Name]"
          return ("%s:%d:%d: %s"):format(path, item.lnum, item.col, vim.trim(item.text))
        end,
      }, function(item, index)
        if item and index and host.current(request, true) then
          jump(index)
        end
      end)
    end
  elseif mode == "loclist" then
    vim.fn.setloclist(request.win, {}, " ", list)
    vim.cmd.lopen()
  else
    vim.fn.setqflist({}, " ", list)
    vim.cmd.copen()
  end
end

local function apply_action(request, entry, opts)
  if not host.current(request, true) then
    return
  end
  local client, action = entry.client, entry.action
  local function apply(resolved)
    if not host.current(request, true) then
      return
    end
    if resolved.disabled then
      host.report(opts, resolved.disabled.reason)
      return
    end
    local command = type(resolved.command) == "string" and resolved or resolved.command
    if resolved.edit then
      local _, err = host.apply_edit(request, resolved.edit, client.offset_encoding)
      if err then
        host.report(opts, err)
        return
      end
      if command then
        local tick = api.nvim_buf_get_changedtick(request.source)
        require("vimoi.render").register(request.source, function(_, render_error)
          if render_error then
            host.report(opts, render_error)
          elseif
            api.nvim_get_current_buf() == request.source
            and api.nvim_get_current_win() == request.win
            and api.nvim_buf_get_changedtick(request.source) == tick
          then
            local updated = host.snapshot(opts, true)
            if updated then
              host.execute_command(updated, client, command, opts)
            end
          end
        end, { once = true })
      end
    elseif command then
      host.execute_command(request, client, command, opts)
    else
      host.report(opts, "code action returned no edit")
    end
  end
  if not action.edit and type(action.command) ~= "string" and client:supports_method("codeAction/resolve") then
    client:request("codeAction/resolve", action, function(err, resolved)
      if err then
        host.report(opts, err.message)
      elseif resolved then
        apply(resolved)
      end
    end, request.output)
  else
    apply(action)
  end
end

---@param name string
---@param opts? VimoiLspOptions
---@param argument? string|lsp.ReferenceContext
---@return function? cancel
function M.request(name, opts, argument)
  vim.validate("name", name, "string")
  vim.validate("opts", opts, "table", true)
  local method = assert(methods[name], "unsupported host LSP feature: " .. name)
  -- CursorHold callers should quietly skip unavailable host highlights.
  opts = opts or { silent = name == "document_highlight" }
  local request = host.snapshot(opts, name == "document_symbol")
  if not request then
    return
  end
  local clients = vim.lsp.get_clients({ bufnr = request.output, method = method })
  if name == "rename" then
    clients = vim.tbl_filter(function(client)
      return (not opts.name or client.name == opts.name) and (not opts.filter or opts.filter(client))
    end, clients)
  end
  if #clients == 0 then
    host.report(opts, "no attached host LSP supports " .. name)
    return
  end
  if name == "rename" then
    local function rename(client)
      local params = host.params(request, client)
      local function send(default_name)
        local function submit(new_name)
          if not new_name or new_name == "" or not host.current(request, true) then
            return
          end
          params.newName = new_name
          client:request(method, params, function(err, result)
            if not host.current(request) then
              return
            end
            if err then
              host.report(opts, err.message)
            elseif result then
              local _, edit_error = host.apply_edit(request, result, client.offset_encoding)
              if edit_error then
                host.report(opts, edit_error)
              end
            end
          end, request.output)
        end
        if type(argument) == "string" then
          submit(argument)
        else
          vim.ui.input({ prompt = "New name: ", default = default_name or vim.fn.expand("<cword>") }, submit)
        end
      end
      if client:supports_method("textDocument/prepareRename") then
        client:request("textDocument/prepareRename", params, function(err, result)
          if not host.current(request, true) then
            return
          end
          if err or not result then
            host.report(opts, err and err.message or "symbol cannot be renamed")
          else
            send(result.placeholder)
          end
        end, request.output)
      else
        send()
      end
    end
    table.sort(clients, function(a, b)
      return a.id < b.id
    end)
    if #clients == 1 then
      rename(clients[1])
    else
      vim.ui.select(clients, {
        prompt = "Rename with:",
        format_item = function(client)
          return client.name
        end,
      }, function(client)
        if client and host.current(request, true) then
          rename(client)
        end
      end)
    end
    return
  end
  local by_id = {}
  for _, client in ipairs(clients) do
    by_id[client.id] = client
  end
  ---@type integer?, integer?
  local range_first, range_last = request.byte, request.byte
  local selection = opts.range
  if name == "code_action" and not selection then
    local mode = api.nvim_get_mode().mode
    if mode == "v" or mode == "V" then
      local first, last = vim.fn.getpos("v"), vim.fn.getpos(".")
      if first[2] > last[2] or first[2] == last[2] and first[3] > last[3] then
        first, last = last, first
      end
      if mode == "V" then
        first[3] = 1
        last[3] = #api.nvim_buf_get_lines(request.source, last[2] - 1, last[2], false)[1]
      end
      selection = { start = { first[2], first[3] - 1 }, ["end"] = { last[2], last[3] - 1 } }
    end
  end
  if name == "code_action" and selection then
    -- Mark ends point at the final character; use codepoints for native
    -- inclusive/exclusive selection rules before converting to bytes.
    local range =
      vim.lsp.util.make_given_range_params(selection.start, selection["end"], request.source, "utf-32").range
    range_first, range_last = positions.output_range(request.map, request.source, range, "utf-32")
    if not range_first or not range_last then
      host.report(opts, "selection must map to continuous literal rendered text")
      return
    end
  end
  local cancel_lsp = vim.lsp.buf_request_all(request.output, method, function(client)
    local params = host.params(request, client)
    if name == "references" then
      params.context = type(argument) == "table" and argument or { includeDeclaration = true }
    elseif name == "signature_help" then
      params.context = { triggerKind = 1, isRetrigger = false }
    elseif name == "document_symbol" then
      params.position = nil
    elseif name == "code_action" then
      params.position = nil
      params.range = {
        start = positions.from_byte(request.map, request.output, "output", assert(range_first), client.offset_encoding),
        ["end"] = positions.from_byte(
          request.map,
          request.output,
          "output",
          assert(range_last),
          client.offset_encoding
        ),
      }
      local diagnostics = {}
      local namespaces =
        { vim.lsp.diagnostic.get_namespace(client.id, false), vim.lsp.diagnostic.get_namespace(client.id, true) }
      for _, namespace in ipairs(namespaces) do
        for _, diagnostic in ipairs(vim.diagnostic.get(request.output, { namespace = namespace })) do
          local raw = diagnostic.user_data and diagnostic.user_data.lsp
          if raw then
            local first =
              positions.to_byte(request.map, request.output, "output", raw.range.start, client.offset_encoding)
            local last =
              positions.to_byte(request.map, request.output, "output", raw.range["end"], client.offset_encoding)
            if first and last and first <= range_last and last >= range_first then
              diagnostics[#diagnostics + 1] = raw
            end
          end
        end
      end
      local context = vim.deepcopy(opts.context or {})
      if context.diagnostics then
        -- Supplied diagnostics are source positions encoded for this client.
        -- Map them before forwarding; projected diagnostic.user_data is not used.
        local mapped = {}
        for _, diagnostic in ipairs(context.diagnostics) do
          local item = vim.deepcopy(diagnostic)
          local first, last = positions.output_range(request.map, request.source, item.range, client.offset_encoding)
          if first and last then
            item.range = {
              start = positions.from_byte(request.map, request.output, "output", first, client.offset_encoding),
              ["end"] = positions.from_byte(request.map, request.output, "output", last, client.offset_encoding),
            }
            mapped[#mapped + 1] = item
          end
        end
        context.diagnostics = mapped
      else
        context.diagnostics = diagnostics
      end
      context.triggerKind = context.triggerKind or 1
      params.context = context
    end
    return params
  end, function(results)
    require("vimoi.core.util").async(function()
      if not host.current(request, true) then
        return
      end
      local locations, actions, highlights, highlight_seen = {}, {}, {}, {}
      local ids = vim.tbl_keys(results)
      table.sort(ids)
      local signature_shown = false
      for _, id in ipairs(ids) do
        local response, client = results[id], by_id[id]
        if response.err then
          vim.lsp.log.error(response.err.code, response.err.message)
        elseif response.result and client then
          local result, encoding = response.result, client.offset_encoding
          if name == "code_action" then
            for _, action in ipairs(result) do
              local only = opts.context and opts.context.only
              local kind_allowed = not only
              for _, kind in ipairs(only or {}) do
                if action.kind and (action.kind == kind or vim.startswith(action.kind, kind .. ".")) then
                  kind_allowed = true
                end
              end
              if kind_allowed and not action.disabled and (not opts.filter or opts.filter(action, id)) then
                actions[#actions + 1] = { action = action, client = client }
              end
            end
          elseif name == "signature_help" then
            if not signature_shown then
              local lines, hl =
                vim.lsp.util.convert_signature_help_to_markdown_lines(result, vim.bo[request.output].filetype)
              if lines and #lines > 0 then
                local buf = vim.lsp.util.open_floating_preview(
                  lines,
                  "markdown",
                  vim.tbl_extend("force", opts, { focus_id = "vimoi.signature_help" })
                )
                if hl then
                  vim.hl.range(
                    buf,
                    api.nvim_create_namespace("vimoi-signature"),
                    "LspSignatureActiveParameter",
                    { hl[1], hl[2] },
                    { hl[3], hl[4] }
                  )
                end
                signature_shown = true
              end
            end
          elseif name == "document_highlight" then
            for _, item in ipairs(result) do
              local range = host.range(request, item.range, encoding)
              local key = vim.inspect({ range, item.kind })
              if range and not highlight_seen[key] then
                highlight_seen[key] = true
                highlights[#highlights + 1] = { range = range, kind = item.kind }
              end
            end
          elseif name == "document_symbol" then
            local function collect(symbols)
              for _, symbol in ipairs(symbols) do
                locations[#locations + 1] = {
                  location = symbol.location or {
                    uri = vim.uri_from_bufnr(request.output),
                    range = symbol.selectionRange or symbol.range,
                  },
                  encoding = encoding,
                  name = symbol.name,
                }
                if symbol.children then
                  collect(symbol.children)
                end
              end
            end
            collect(result)
          else
            if result.uri or result.targetUri then
              result = { result }
            end
            for _, item in ipairs(result) do
              locations[#locations + 1] = { location = item, encoding = encoding }
            end
          end
        end
      end
      if name == "code_action" then
        if #actions == 0 then
          host.report(opts, "no code actions available")
        elseif #actions == 1 and opts.apply then
          apply_action(request, actions[1], opts)
        else
          vim.ui.select(actions, {
            prompt = "Code actions:",
            format_item = function(entry)
              return entry.action.title .. " [" .. entry.client.name .. "]"
            end,
          }, function(entry)
            if entry then
              apply_action(request, entry, opts)
            end
          end)
        end
      elseif name == "document_highlight" then
        vim.lsp.util.buf_clear_references(request.source)
        vim.lsp.util.buf_highlight_references(request.source, highlights, "utf-8")
        api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "TextChanged", "TextChangedI", "BufLeave" }, {
          buffer = request.source,
          once = true,
          callback = function()
            vim.lsp.util.buf_clear_references(request.source)
          end,
        })
      elseif name ~= "signature_help" then
        local mapped = host.locations(request, locations)
        if host.current(request, true) then
          list_results(request, name, mapped, opts)
        end
      elseif not signature_shown then
        host.report(opts, "no signature help available")
      end
    end)
  end)
  return function()
    request.cancelled = true
    cancel_lsp()
    if request.cancel_location then
      request.cancel_location()
    end
  end
end

return M
