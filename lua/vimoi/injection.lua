-- Queries can run inside Markdown before setup or any gotmpl FileType event.
-- Keep registration independent of template highlighting and rendered state.
vim.treesitter.query.add_directive("vimoi-target-language!", function(_, _, source, _, metadata)
  if type(source) ~= "number" or not vim.api.nvim_buf_is_valid(source) then
    return
  end
  local language = vim.b[source].vimoi_template_language
  if language and language ~= "" and require("vimoi").config.highlight.mode == "injection" then
    metadata["injection.language"] = language
  end
end, { force = true })
