-- Optional real integration: VIMOI_TEST_CONFORM=/path/to/conform.nvim.
if not vim.env.VIMOI_TEST_CONFORM then
  print("SKIP host Conform integration: set VIMOI_TEST_CONFORM")
  return
end
vim.opt.runtimepath:append(vim.env.VIMOI_TEST_CONFORM)
dofile("tests/helpers/setup.lua")({ diagnostics = { enabled = false }, render = { validate = false } })
local util = require("vimoi.core.util")
local sessions = require("vimoi.render")
local await = dofile("tests/helpers/await.lua")
local source_map = require("vimoi.render.source_map")
local buf = vim.api.nvim_create_buf(false, true)
local source = 'local x=1\n{{ "-- generated" }}\n'
util.set_buffer_text(buf, source)
local state = sessions.update(buf, assert(await(source_map.trace, source)))
require("vimoi.editor.highlight").configure_template_buffer(buf, "lua")
assert(sessions.get(buf).buf == state.buf and vim.bo[state.buf].filetype == "lua")
assert(#vim.api.nvim_list_wins() == 1, "test unexpectedly opened preview")
local conform = require("conform")
conform.setup({ formatters_by_ft = { lua = { "stylua" } } })
assert(require("vimoi.api").format({
  buf = buf,
  gotmpl = false,
  formatter = function(output)
    local err
    local ran = conform.format({ bufnr = output, async = false }, function(message)
      err = message
    end)
    return not ran or err == nil
  end,
}))
assert(util.buffer_text(buf) == 'local x = 1\n{{ "-- generated" }}\n')
assert(
  vim.wait(3000, function()
    return sessions.is_current(buf, state.map)
  end, 5),
  "Conform output did not rebuild"
)
assert(util.buffer_text(state.buf) == "local x = 1\n-- generated\n")
assert(sessions.is_current(buf, state.map))
assert(vim.bo[state.buf].filetype == "lua", "host filetype was not prepared for the formatter")
print("Host Conform: existing filetype configuration and external StyLua formatter reused")
