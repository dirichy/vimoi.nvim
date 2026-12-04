---@diagnostic disable: duplicate-set-field -- Count real index scans and CLI queries.
local cli = require("vimoi.core.cli")
local root = vim.fn.tempname()
local source, target = root .. "/source", root .. "/target"
vim.fn.mkdir(source, "p")
local config = root .. "/chezmoi.toml"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(source),
  "destDir = " .. vim.json.encode(target),
}, config)
vim.fn.writefile({ "one" }, source .. "/dot_one")
cli.setup("chezmoi", config, source)
local original_run, original_dir = cli.run, vim.fs.dir
local queries, scans = 0, 0
cli.run = function(args, opts)
  if args[1] == "target-path" then
    queries = queries + 1
  end
  return original_run(args, opts)
end
vim.fs.dir = function(path, opts)
  if path == source then
    scans = scans + 1
  end
  return original_dir(path, opts)
end
local cached = { lookup = "cached" }
-- Even a cold miss initializes a complete index once.
assert(cli.counterpart_path(target .. "/missing", cached) == "")
assert(queries == 1)
local before_scans = scans
for _ = 1, 100 do
  assert(cli.counterpart_path(target .. "/missing", cached) == "")
end
assert(queries == 1 and scans == before_scans)
assert(cli.counterpart_path(target .. "/.one", cached) == source .. "/dot_one")

-- New sources can be missed deliberately; strict lookups and refresh recover.
vim.fn.writefile({ "two" }, source .. "/dot_two")
assert(cli.counterpart_path(target .. "/.two", cached) == "" and queries == 1)
local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(buf, source .. "/dot_two")
local data = { chezmoi = { sourceDir = source, destDir = target, configFile = config } }
for _ = 1, 100 do
  local completion = cli.data_for_completion(data, buf)
  assert(completion.chezmoi.targetFile == "" and vim.deep_equal(completion.chezmoi.args, { "cat" }))
end
assert(queries == 1 and scans == before_scans, "completion misses rebuilt the path index")
assert(cli.counterpart_path(target .. "/.two") == source .. "/dot_two" and queries == 2)
assert(cli.data_for_completion(data, buf).chezmoi.targetFile == target .. "/.two")
assert(cli.counterpart_path(target .. "/.two", cached) == source .. "/dot_two")
vim.fn.writefile({ "three" }, source .. "/dot_three")
assert(cli.counterpart_path(target .. "/.three", cached) == "")
cli.invalidate("paths")
assert(cli.counterpart_path(target .. "/.three", cached) == source .. "/dot_three" and queries == 3)

-- A deleted positive entry becomes a cheap miss, retaining unrelated mappings.
assert(vim.uv.fs_unlink(source .. "/dot_one"))
before_scans = scans
assert(cli.counterpart_path(target .. "/.one", cached) == "")
assert(queries == 3 and scans == before_scans)
assert(cli.counterpart_path(target .. "/.two", cached) == source .. "/dot_two")
for _ = 1, 3 do
  assert(cli.counterpart_path(target .. "/missing") == "")
end
assert(queries == 6 and scans == before_scans + 3, "strict misses stopped rebuilding")

-- An empty successful index must also remember it was initialized.
assert(vim.uv.fs_unlink(source .. "/dot_two"))
assert(vim.uv.fs_unlink(source .. "/dot_three"))
cli.invalidate("paths")
assert(cli.counterpart_path(target .. "/missing", cached) == "")
before_scans = scans
for _ = 1, 100 do
  assert(cli.counterpart_path(target .. "/missing", cached) == "")
end
assert(scans == before_scans and queries == 6)
---@type any Deliberately invalid caller input.
local invalid_lookup = { lookup = "typo" }
assert(not pcall(cli.counterpart_path, target, invalid_lookup))
cli.run, vim.fs.dir = original_run, original_dir
print(
  "Cached paths: cold initialization, 100 warm misses without scans/queries, strict misses, creation, deletion, refresh and empty index verified"
)
