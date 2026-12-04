-- Compare lifecycle behavior with native diff, then exercise hidden template writes.
local util = require("vimoi.core.util")
local api = require("vimoi.api")
local views = require("vimoi.compare")
vim.opt.hidden = true
vim.opt.swapfile = false
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/source/.chezmoitemplates", "p")
vim.fn.mkdir(root .. "/target", "p")
local config = root .. "/chezmoi.toml"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(root .. "/source"),
  "destDir = " .. vim.json.encode(root .. "/target"),
}, config)
vim.env.VIMOI_TEST_SOURCE = root .. "/source"
vim.env.VIMOI_TEST_DESTINATION = root .. "/target"
vim.env.VIMOI_TEST_CONFIG = config
dofile("tests/helpers/setup.lua")({
  chezmoi_source_dir = root .. "/source",
  chezmoi_config_path = config,
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false },
  watch = { buffer_write_fallback = true },
})
local default_diffopt = vim.o.diffopt
local index = 0
local function open(native)
  index = index + 1
  vim.cmd.tabnew()
  vim.o.diffopt = default_diffopt
  local source, target = root .. "/source/" .. index .. ".lua.tmpl", root .. "/target/" .. index .. ".lua"
  vim.fn.writefile({ 'local value = "before"', '{{ "-- dynamic" }}' }, source)
  vim.fn.writefile({ 'local value = "after"', "-- dynamic" }, target)
  if native then
    vim.cmd.edit(source)
    vim.cmd.diffthis()
    local source_win, source_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    vim.cmd.vsplit(target)
    vim.cmd.diffthis()
    vim.api.nvim_set_current_win(source_win)
    return {
      source_win = source_win,
      source_buf = source_buf,
      target_win = vim.fn.win_getid(vim.fn.winnr("#")),
      target_buf = vim.fn.bufnr(target),
    }
  end
  api.diff_files(source, target)
  local view = assert(views.current())
  dofile("tests/helpers/diff.lua")()
  return view
end
local function await(check)
  assert(vim.wait(5000, check, 10), "native lifecycle test timed out")
end
local function diff_flags(view)
  return { vim.wo[view.source_win].diff, vim.wo[view.target_win].diff }
end
for _, scenario in ipairs({
  "hide",
  "duplicate",
  "close",
  "close_without_closeoff",
  "matching",
}) do
  local expected
  for _, native in ipairs({ true, false }) do
    local view = open(native)
    local result
    if scenario == "hide" then
      vim.cmd.enew()
      result = diff_flags(view)
      if not native then
        assert(views.current() == nil and not view.closed)
        vim.api.nvim_set_current_win(view.target_win)
        assert(views.current() == view and api.put_hunk())
        assert(util.buffer_text(view.source_buf):find('value = "after"', 1, true))
        vim.api.nvim_set_current_win(view.source_win)
      end
      vim.cmd.buffer(view.source_buf)
      assert(vim.wo.diff)
      if not native then
        assert(views.current() == view)
        assert(vim.fn.maparg("do", "n", false, true).callback == api.get_hunk)
      end
    elseif scenario == "duplicate" then
      vim.cmd.split()
      local duplicate = vim.api.nvim_get_current_win()
      vim.api.nvim_win_close(view.source_win, true)
      result = { vim.wo[duplicate].diff, vim.wo[view.target_win].diff }
      if not native then
        assert(not view.closed and views.current() == view)
        assert(api.get_hunk())
        assert(util.buffer_text(view.source_buf):find('value = "after"', 1, true))
      end
    elseif scenario == "close" or scenario == "close_without_closeoff" then
      if scenario == "close_without_closeoff" then
        vim.opt.diffopt:remove("closeoff")
      end
      vim.api.nvim_win_close(view.source_win, true)
      result = { vim.wo[view.target_win].diff }
      if not native and scenario == "close_without_closeoff" then
        vim.api.nvim_set_current_win(view.target_win)
        assert(views.current() == view and api.put_hunk())
      end
    else
      util.set_buffer_text(
        view.target_buf,
        native and util.buffer_text(view.source_buf) or 'local value = "before"\n-- dynamic\n'
      )
      vim.cmd.diffupdate()
      result = diff_flags(view)
    end
    if native then
      expected = result
    else
      assert(vim.deep_equal(result, expected), scenario .. ": " .. vim.inspect({ expected, result }))
    end
  end
end

-- Real gf -> edit include -> save -> Ctrl-O, without an extra split.
local include = root .. "/source/.chezmoitemplates/shared.lua"
vim.fn.writefile({ 'local shared = "before"' }, include)
local source, target = root .. "/source/include.lua.tmpl", root .. "/target/include.lua"
vim.fn.writefile({ '{{ includeTemplate "shared.lua" . }}' }, source, "b")
vim.fn.writefile({ 'local shared = "after"' }, target)
vim.cmd.tabnew()
api.diff_files(source, target)
local view = assert(views.current())
dofile("tests/helpers/diff.lua")()
vim.api.nvim_win_set_cursor(0, { 1, 22 })
vim.cmd.normal("gf")
assert(vim.api.nvim_buf_get_name(0) == include and not view.closed)
assert(not vim.wo.diff and vim.wo[view.target_win].diff)
util.set_buffer_text(0, 'local shared = "after"\n')
vim.cmd.write()
await(function()
  return #view.hunks == 0
end)
vim.cmd('execute "normal! \\<C-O>"')
assert(vim.api.nvim_get_current_buf() == view.source_buf and views.current() == view)
assert(vim.wo.diff and vim.wo[view.target_win].diff)
assert(util.buffer_text(view.source_buf) == '{{ includeTemplate "shared.lua" . }}')

vim.api.nvim_set_current_win(view.source_win)
vim.cmd.enew()
-- Explicitly ending the relation also removes hidden native participants.
views.close(view)
assert(view.closed and not vim.wo[view.target_win].diff)
vim.api.nvim_win_call(view.target_win, function()
  vim.cmd.diffthis()
  vim.cmd.diffupdate()
  assert(vim.fn.diff_hlID(1, 1) == 0, "hidden source remained in native diff")
  vim.cmd.diffoff()
end)
vim.api.nvim_buf_delete(view.source_buf, { force = true })
vim.fn.delete(root, "rf")
print("Native lifecycle: hiding, reentry, duplicates, closeoff, gf and include refresh verified")
