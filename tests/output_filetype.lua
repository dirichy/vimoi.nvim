dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, highlight = { mode = "injection" } })
local sessions = require("vimoi.render")
local util = require("vimoi.core.util")
local source = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(source, vim.fn.tempname() .. ".lua.tmpl")
util.set_buffer_text(source, "local value = 1\n")
local events = {}
vim.api.nvim_create_autocmd("FileType", {
  callback = function(args)
    if vim.b[args.buf].vimoi_output_source == source then
      assert(vim.bo[args.buf].readonly and not vim.bo[args.buf].modifiable)
      assert(vim.bo[args.buf].buftype == "", "FileType ran before normal-buffer initialization")
      events[#events + 1] = { buf = args.buf, filetype = vim.bo[args.buf].filetype }
    end
  end,
})
require("vimoi.editor.highlight").configure_template_buffer(source, "lua")
local state = sessions.get(source)
local output = state.buf
assert(vim.bo[output].filetype == "lua" and #events == 1)
assert(vim.bo[output].buftype == "" and not vim.bo[output].buflisted)
assert(not pcall(vim.api.nvim_buf_set_lines, output, 0, -1, false, { "unexpected" }))
sessions.get(source)
assert(#events == 1, "cached access repeated FileType")
vim.api.nvim_set_current_buf(source)
require("vimoi.api").preview()
local preview = assert(require("vimoi.compare").current())
assert(vim.wait(5000, function()
  return not preview.loading
end, 5))
assert(preview.target_buf == output and #events == 1, "opening preview repeated FileType")
require("vimoi.compare").close(preview)
assert(#events == 1, "closing preview repeated FileType")
require("vimoi.editor.highlight").configure_template_buffer(source, "yaml")
assert(vim.bo[output].filetype == "yaml" and #events == 2, "host change did not refresh output filetype")
vim.api.nvim_buf_delete(output, { force = true })
state = sessions.get(source)
assert(state.buf ~= output and vim.bo[state.buf].filetype == "yaml" and #events == 3)
print(
  "Output filetype: host initialization, native hooks, read-only protection, reuse, host changes and recreation verified"
)
