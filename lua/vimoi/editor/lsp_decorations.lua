local M = {}
local api = vim.api
local sessions = require("vimoi.render")
local host = require("vimoi.editor.host_lsp")
local positions = require("vimoi.editor.lsp_position")
local methods = { inlay_hint = "textDocument/inlayHint", semantic_tokens = "textDocument/semanticTokens/full" }
local namespaces = {
  inlay_hint = api.nvim_create_namespace("vimoi-inlay-hint"),
  semantic_tokens = api.nvim_create_namespace("vimoi-semantic-tokens"),
}

---@class VimoiLspDecorations
---@field enabled table<string, boolean>
---@field cancel table<string, function>
---@field stop? function
---@field revision integer
local buffers = {} ---@type table<integer, VimoiLspDecorations>

---@param source integer
---@param name string
local function clear(source, name)
  local state = buffers[source]
  if state and state.cancel[name] then
    state.cancel[name]()
    state.cancel[name] = nil
  end
  if api.nvim_buf_is_valid(source) then
    api.nvim_buf_clear_namespace(source, namespaces[name], 0, -1)
  end
end

---@param source integer
---@param state VimoiLspDecorations
local function update(source, state)
  local session = sessions.get(source)
  local map = session.map
  if not map or not sessions.is_current(source, map) then
    return
  end
  state.revision = state.revision + 1
  local revision = state.revision
  ---@type VimoiLspRequest
  local request = {
    source = source,
    output = session.buf,
    map = map,
    tick = api.nvim_buf_get_changedtick(session.buf),
    byte = 0,
    win = 0,
    cursor = {},
  }
  for name in pairs(state.enabled) do
    if state.cancel[name] then
      state.cancel[name]()
      state.cancel[name] = nil
    end
    local clients = {}
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = request.output, method = methods[name] })) do
      clients[client.id] = client
    end
    if next(clients) then
      state.cancel[name] = vim.lsp.buf_request_all(request.output, methods[name], function(client)
        local params = { textDocument = { uri = vim.uri_from_bufnr(request.output) } }
        if name == "inlay_hint" then
          params.range = {
            start = { line = 0, character = 0 },
            ["end"] = positions.from_byte(map, request.output, "output", map.output_size, client.offset_encoding),
          }
        end
        return params
      end, function(results)
        if
          buffers[source] ~= state
          or state.revision ~= revision
          or not state.enabled[name]
          or not host.current(request)
        then
          return
        end
        local marks, seen = {}, {}
        local ids = vim.tbl_keys(results)
        table.sort(ids)
        for _, id in ipairs(ids) do
          local response, client = results[id], clients[id]
          if response.err then
            vim.lsp.log.error(response.err.code, response.err.message)
          elseif response.result and client then
            if name == "inlay_hint" then
              for _, hint in ipairs(response.result) do
                local byte = positions.to_byte(map, request.output, "output", hint.position, client.offset_encoding)
                local first = byte and positions.project(map, byte, byte)
                if first then
                  local label = hint.label
                  if type(label) == "table" then
                    local parts = {}
                    for _, part in ipairs(label) do
                      parts[#parts + 1] = part.value
                    end
                    label = table.concat(parts)
                  end
                  label = (hint.paddingLeft and " " or "")
                    .. label:gsub("[\r\n]", " ")
                    .. (hint.paddingRight and " " or "")
                  local key = first .. ":" .. label
                  if not seen[key] then
                    seen[key] = true
                    local row, col = require("vimoi.render.source_map").byte_to_position(map, "source", first)
                    marks[#marks + 1] = {
                      row,
                      col,
                      { virt_text = { { label, "LspInlayHint" } }, virt_text_pos = "inline", right_gravity = false },
                    }
                  end
                end
              end
            else
              local provider = client.server_capabilities.semanticTokensProvider
              local legend = provider and provider.legend
              local data = response.result.data or {}
              local row, col = 0, 0
              for index = 1, #data - 4, 5 do
                row = row + data[index]
                col = data[index] == 0 and col + data[index + 1] or data[index + 1]
                local range = host.range(request, {
                  start = { line = row, character = col },
                  ["end"] = { line = row, character = col + data[index + 2] },
                }, client.offset_encoding)
                local token_type = legend and legend.tokenTypes[data[index + 3] + 1]
                if range and token_type then
                  local ft = vim.bo[request.output].filetype
                  local groups = { "@lsp.type." .. token_type .. "." .. ft }
                  for modifier, modifier_name in ipairs(legend.tokenModifiers) do
                    if bit.band(data[index + 4], bit.lshift(1, modifier - 1)) ~= 0 then
                      groups[#groups + 1] = "@lsp.mod." .. modifier_name .. "." .. ft
                      groups[#groups + 1] = "@lsp.typemod." .. token_type .. "." .. modifier_name .. "." .. ft
                    end
                  end
                  local key = vim.inspect({ range, groups })
                  if not seen[key] then
                    seen[key] = true
                    marks[#marks + 1] = {
                      range.start.line,
                      range.start.character,
                      {
                        end_row = range["end"].line,
                        end_col = range["end"].character,
                        hl_group = groups,
                        priority = vim.hl.priorities.semantic_tokens,
                      },
                    }
                  end
                end
              end
            end
          end
        end
        -- Retain harmless old marks while the next snapshot is in flight.
        api.nvim_buf_clear_namespace(source, namespaces[name], 0, -1)
        for _, mark in ipairs(marks) do
          api.nvim_buf_set_extmark(source, namespaces[name], mark[1], mark[2], mark[3])
        end
      end)
    else
      clear(source, name)
    end
  end
end

---@param name "inlay_hint"|"semantic_tokens"
---@param opts? VimoiLspOptions
function M.enable(name, opts)
  opts = opts or {}
  local source = opts.bufnr and opts.bufnr ~= 0 and opts.bufnr or api.nvim_get_current_buf()
  local state = buffers[source]
  if opts.enable == false then
    clear(source, name)
    if state then
      state.enabled[name] = nil
      if not next(state.enabled) then
        if state.stop then
          state.stop()
        end
        buffers[source] = nil
      end
    end
    return
  end
  if vim.bo[source].filetype ~= "gotmpl" then
    host.report(opts, "host LSP requires a gotmpl source buffer")
    return
  end
  if not state then
    state = { enabled = {}, cancel = {}, revision = 0 }
    buffers[source] = state
  end
  state.enabled[name] = true
  if state.stop then
    update(source, state)
  else
    state.stop = sessions.register(source, function(_, err)
      if buffers[source] ~= state then
        return
      end
      if err then
        state.revision = state.revision + 1
        for feature in pairs(state.enabled) do
          clear(source, feature)
        end
      else
        update(source, state)
      end
    end)
  end
end

---@param name "inlay_hint"|"semantic_tokens"
---@param source? integer Defaults to the current buffer.
---@return boolean
function M.is_enabled(name, source)
  source = source and source ~= 0 and source or api.nvim_get_current_buf()
  return buffers[source] ~= nil and buffers[source].enabled[name] == true
end

local group = api.nvim_create_augroup("vimoi-lsp-decorations", { clear = true })
api.nvim_create_autocmd({ "BufWipeout", "FileType" }, {
  group = group,
  callback = function(args)
    local state = buffers[args.buf]
    if not state or args.event == "FileType" and vim.bo[args.buf].filetype == "gotmpl" then
      return
    end
    for name in pairs(state.enabled) do
      clear(args.buf, name)
    end
    if state.stop then
      state.stop()
    end
    buffers[args.buf] = nil
  end,
})

api.nvim_create_autocmd({ "LspAttach", "LspDetach" }, {
  group = group,
  callback = function(args)
    local source = vim.b[args.buf].vimoi_output_source
    if source and buffers[source] then
      vim.schedule(function()
        if buffers[source] then
          update(source, buffers[source])
        end
      end)
    end
  end,
})

return M
