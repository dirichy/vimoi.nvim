---@diagnostic disable: duplicate-set-field -- Count real path-index queries.
vim.opt.swapfile = false
local root = vim.fn.tempname()
local source, target = root .. "/source", root .. "/target"
vim.fn.mkdir(source, "p")
vim.fn.mkdir(target, "p")
local config = root .. "/chezmoi.toml"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(source),
  "destDir = " .. vim.json.encode(target),
}, config)
vim.fn.writefile({ "managed" }, source .. "/known")
for index = 1, 8 do
  vim.fn.writefile({ "unmanaged" }, target .. "/free" .. index .. ".lua")
end
dofile("tests/helpers/setup.lua")({
  chezmoi_source_dir = source,
  chezmoi_config_path = config,
  chezmoi_executable = "chezmoi",
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
})
local cli, goto_file = require("vimoi.core.cli"), require("vimoi.editor.goto")
local original_run, queries = cli.run, 0
cli.run = function(args, opts)
  if args[1] == "target-path" and #args > 1 then
    queries = queries + 1
  end
  return original_run(args, opts)
end
assert(cli.counterpart_path(source .. "/known") == target .. "/known" and queries == 1)
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(buf, source .. "/.chezmoiignore")
vim.api.nvim_set_current_buf(buf)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "free*.lua" })
for _ = 1, 5 do
  local paths = assert(goto_file.resolve(buf, 0, 1))
  assert(#paths == 8 and paths[1] == target .. "/free1.lua")
end
assert(queries == 1, "glob's unmanaged results repeatedly rebuilt the index")
vim.fn.writefile({ "unmanaged" }, source .. "/free1.lua")
assert(assert(goto_file.resolve(buf, 0, 1))[1] == target .. "/free1.lua")
assert(queries == 1, "a deliberate cached miss rebuilt the index")
cli.invalidate("paths")
local refreshed = assert(goto_file.resolve(buf, 0, 1))
assert(vim.tbl_contains(refreshed, source .. "/free1.lua") and queries == 2)

-- Finding a newly created symlink source's own target stays strict, while
-- preferring the source for the link's contents is only a cached probe.
local link = source .. "/symlink_new"
vim.fn.writefile({ "free2.lua" }, link)
local link_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(link_buf, link)
vim.api.nvim_buf_set_lines(link_buf, 0, -1, false, { "free2.lua" })
assert(assert(goto_file.resolve(link_buf, 0, 1))[1] == target .. "/free2.lua")
assert(queries == 3, "new symlink source did not use a strict lookup")
vim.fn.writefile({ "unmanaged" }, source .. "/free2.lua")
for _ = 1, 10 do
  assert(assert(goto_file.resolve(link_buf, 0, 1))[1] == target .. "/free2.lua")
end
assert(queries == 3)
cli.invalidate("paths")
assert(assert(goto_file.resolve(link_buf, 0, 1))[1] == source .. "/free2.lua")
assert(queries == 4)
cli.run = original_run
print(
  "gf cached probes: unmanaged glob batches, symlink targets, deliberate misses and refresh; strict symlink-source discovery retained"
)
