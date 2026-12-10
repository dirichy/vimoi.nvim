local M = {}
local function in_tag(buf)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local win = buf == vim.api.nvim_get_current_buf() and vim.api.nvim_get_current_win() or vim.fn.bufwinid(buf)
  if win < 0 then
    return false
  end
  local cursor = vim.api.nvim_win_get_cursor(win)
  local byte = vim.api.nvim_buf_get_offset(buf, cursor[1] - 1) + cursor[2]
  return require("vimoi.parser").in_tag(require("vimoi.core.util").buffer_text(buf), byte)
end

-- Keep ordinary buffers on Neovim's own implementation, including user handlers.
local function request(name, opts, argument)
  local buf = opts and opts.bufnr or 0
  if vim.bo[buf].filetype ~= "gotmpl" then
    if name == "rename" or name == "references" then
      return vim.lsp.buf[name](argument, opts)
    end
    return vim.lsp.buf[name](opts)
  end
  if name ~= "document_symbol" and in_tag(buf) then
    -- Tags have no host position. Keep Vim's text-based declaration lookup.
    if name == "definition" or name == "declaration" then
      vim.cmd.normal({ args = { name == "definition" and "gd" or "gD" }, bang = true })
    end
    return
  end
  return require("vimoi.editor.lsp").request(name, opts, argument)
end

---@param opts? vim.lsp.LocationOpts
function M.definition(opts)
  return request("definition", opts)
end

---@param opts? vim.lsp.LocationOpts
function M.declaration(opts)
  return request("declaration", opts)
end

---@param opts? vim.lsp.LocationOpts
function M.type_definition(opts)
  return request("type_definition", opts)
end

---@param opts? vim.lsp.LocationOpts
function M.implementation(opts)
  return request("implementation", opts)
end

---@param context? lsp.ReferenceContext
---@param opts? vim.lsp.ListOpts
function M.references(context, opts)
  vim.validate("context", context, "table", true)
  return request("references", opts, context)
end

---@param opts? vim.lsp.ListOpts
function M.document_symbol(opts)
  return request("document_symbol", opts)
end

function M.document_highlight()
  return request("document_highlight")
end

function M.clear_references()
  vim.lsp.buf.clear_references()
end

---@param opts? vim.lsp.buf.signature_help.Opts
function M.signature_help(opts)
  return request("signature_help", opts)
end

---@param opts? vim.lsp.buf.hover.Opts
function M.hover(opts)
  if vim.bo.filetype ~= "gotmpl" then
    return vim.lsp.buf.hover(opts)
  end
  return require("vimoi.editor.hover").hover(opts)
end

---@param opts? vim.lsp.buf.code_action.Opts
function M.code_action(opts)
  return request("code_action", opts)
end

---@param new_name? string
---@param opts? vim.lsp.buf.rename.Opts
function M.rename(new_name, opts)
  vim.validate("new_name", new_name, "string", true)
  return request("rename", opts, new_name)
end

-- Persistent decorations belong to their own owner, outside the buffer actions.
M.inlay_hint = {}
M.semantic_tokens = {}

---@param enable? boolean Defaults to true.
---@param filter? { bufnr?: integer }
function M.inlay_hint.enable(enable, filter)
  require("vimoi.editor.lsp_decorations").enable("inlay_hint", { enable = enable, bufnr = filter and filter.bufnr })
end

---@param filter? { bufnr?: integer }
---@return boolean
function M.inlay_hint.is_enabled(filter)
  return require("vimoi.editor.lsp_decorations").is_enabled("inlay_hint", filter and filter.bufnr)
end

---@param enable? boolean Defaults to true.
---@param filter? { bufnr?: integer }
function M.semantic_tokens.enable(enable, filter)
  require("vimoi.editor.lsp_decorations").enable(
    "semantic_tokens",
    { enable = enable, bufnr = filter and filter.bufnr }
  )
end

---@param filter? { bufnr?: integer }
---@return boolean
function M.semantic_tokens.is_enabled(filter)
  return require("vimoi.editor.lsp_decorations").is_enabled("semantic_tokens", filter and filter.bufnr)
end

return M
