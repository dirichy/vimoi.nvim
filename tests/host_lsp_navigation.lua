---@diagnostic disable: duplicate-set-field -- Controlled server results and destination-render completion.
vim.opt.swapfile, vim.opt.hidden = false, true
local api = vim.api
local root = vim.fn.tempname()
local sources, targets = root .. "/source", root .. "/target"
vim.fn.mkdir(sources, "p")
vim.fn.mkdir(targets, "p")
local config = root .. "/chezmoi.toml"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(sources),
  "destDir = " .. vim.json.encode(targets),
}, config)
local text = "{{ if true }}local symbol = 1\nprint(symbol){{ end }}\n"
local output = "local symbol = 1\nprint(symbol)\n"
local other_text = '{{ if true }}local label = "名🙂"; local symbol = 2\nreturn symbol{{ end }}\n'
local other_output = 'local label = "名🙂"; local symbol = 2\nreturn symbol\n'
vim.fn.writefile(vim.split(text, "\n", { trimempty = true }), sources .. "/entry.lua.tmpl")
vim.fn.writefile(vim.split(output, "\n", { trimempty = true }), targets .. "/entry.lua")
vim.fn.writefile(vim.split(other_text, "\n", { trimempty = true }), sources .. "/other.lua.tmpl")
vim.fn.writefile(vim.split(other_output, "\n", { trimempty = true }), targets .. "/other.lua")
vim.fn.writefile({ "local plain = 1" }, sources .. "/plain.lua")
vim.fn.writefile({ "local plain = 1" }, targets .. "/plain.lua")
vim.fn.writefile({ "local free = 1" }, targets .. "/free.lua")
vim.fn.writefile({ 'local {{ "generated" }} = 1' }, sources .. "/generated.lua.tmpl")
vim.fn.writefile({ "local generated = 1" }, targets .. "/generated.lua")
vim.cmd("runtime ftdetect/vimoi.lua")
dofile("tests/helpers/setup.lua")({
  chezmoi_source_dir = sources,
  chezmoi_config_path = config,
  chezmoi_executable = "chezmoi",
  diagnostics = { enabled = false },
  highlight = { mode = "disabled" },
  render = { validate = false, debounce = 0 },
})
local lsp, sessions = require("vimoi.lsp"), require("vimoi.render")
local cli, util = require("vimoi.core.cli"), require("vimoi.core.util")
local renderer = require("vimoi.render.source_map")
local await = dofile("tests/helpers/await.lua")
vim.cmd.edit(vim.fn.fnameescape(sources .. "/entry.lua.tmpl"))
local source = api.nvim_get_current_buf()
local function refresh_source(value)
  util.set_buffer_text(source, value)
  sessions.update(source, assert(await(renderer.trace, value, { buf = source })))
  api.nvim_set_current_buf(source)
  local byte = assert(value:find("print(symbol)", 1, true)) - 1
  local row, col = util.byte_to_position(value, byte)
  api.nvim_win_set_cursor(0, { row + 1, col + 6 })
end
refresh_source(text)
local original_run, queries = cli.run, 0
cli.run = function(args, opts)
  if args[1] == "target-path" then
    queries = queries + 1
  end
  return original_run(args, opts)
end
local client = { id = 87, offset_encoding = "utf-16" }
local response, remote_cancelled
vim.lsp.get_clients = function()
  return { client }
end
vim.lsp.buf_request_all = function(_, _, params, callback)
  params(client)
  callback({ [client.id] = { result = response } })
  return function()
    remote_cancelled = true
  end
end
local function location(path, first, last)
  return {
    uri = vim.uri_from_fname(path),
    range = { start = { line = 0, character = first or 6 }, ["end"] = { line = 0, character = last or 12 } },
  }
end
local function query(raw)
  response = { raw }
  local list
  local cancel = lsp.definition({
    silent = true,
    on_list = function(value)
      list = value
    end,
  })
  return function()
    return list
  end, cancel
end
local function item(raw)
  local get = query(raw)
  assert(
    vim.wait(5000, function()
      return get() ~= nil
    end, 5),
    "navigation did not complete"
  )
  assert(#get().items == 1)
  return get().items[1]
end
local target_path = targets .. "/entry.lua"
local target_buf = vim.fn.bufadd(target_path)
local read_file, buffer_text = util.read_file, util.buffer_text
local disk_reads, target_reads = 0, 0
util.read_file = function(path)
  if path == target_path then
    disk_reads = disk_reads + 1
  end
  return read_file(path)
end
util.buffer_text = function(buf)
  if buf == target_buf then
    target_reads = target_reads + 1
  end
  return buffer_text(buf)
end
local function replace_target(value, disk)
  vim.fn.bufload(target_buf)
  util.set_buffer_text(target_buf, value)
  if disk then
    vim.fn.writefile(util.text_lines(value), target_path)
  end
end

-- First reproduce the missing behavior: a real target URI should resolve back
-- to source only when target and current rendering agree.
local found = item(location(target_path))
assert(found.bufnr == source and found.col == #"{{ if true }}local " + 1, vim.inspect(found))
local reads, texts = disk_reads, target_reads
for _ = 1, 5 do
  assert(item(location(target_path)).bufnr == source)
end
assert(disk_reads == reads and target_reads == texts, "matching target was compared repeatedly")

-- End-of-line is outside changedtick on supported Neovim versions.
vim.bo[target_buf].endofline = false
assert(item(location(target_path)).filename == target_path)
vim.bo[target_buf].endofline = true
assert(item(location(target_path)).bufnr == source)

-- Refresh invalidates equality even when the current map itself is reusable.
reads = disk_reads
api.nvim_exec_autocmds("User", { pattern = "VimoiCacheInvalidated", modeline = false })
assert(item(location(target_path)).bufnr == source)
assert(disk_reads == reads + 1, "refresh retained the equality decision")

-- Source-only edits replace the mapping even if output text stays identical.
refresh_source("{{/* cached source shift */}}" .. text)
reads = disk_reads
assert(item(location(target_path)).col == #"{{/* cached source shift */}}{{ if true }}local " + 1)
assert(disk_reads == reads + 1)
refresh_source(text)

-- Edits to the rendered buffer invalidate equality independently of source/map.
local rendered_buf = sessions.get(source).buf
vim.bo[rendered_buf].modifiable = true
util.set_buffer_text(rendered_buf, "-- changed rendering\n" .. output)
vim.bo[rendered_buf].modifiable = false
assert(item(location(target_path)).filename == target_path)
vim.bo[rendered_buf].modifiable = true
util.set_buffer_text(rendered_buf, output)
vim.bo[rendered_buf].modifiable = false
assert(item(location(target_path)).bufnr == source)

replace_target("-- changed target\n" .. output, true)
found = item(location(target_path))
assert(found.filename == target_path and not found.bufnr, "changed target used source coordinates")
reads, texts = disk_reads, target_reads
for _ = 1, 5 do
  assert(item(location(target_path)).filename == target_path)
end
assert(disk_reads == reads and target_reads == texts, "mismatched target was compared repeatedly")
local output_uri = vim.uri_from_bufnr(sessions.get(source).buf)
found = item({ uri = output_uri, range = location(target_path).range })
assert(found.bufnr == source, "the server's current output should not depend on disk target")
replace_target(output, true)

-- Same-size disk edits still invalidate a warm decision; unload also retires it.
local timestamp = os.time() - 10
assert(vim.uv.fs_utime(target_path, timestamp, timestamp))
assert(item(location(target_path)).bufnr == source)
local stat = assert(vim.uv.fs_stat(target_path))
local replacement = target_path .. ".replacement"
vim.fn.writefile(util.text_lines(output:gsub("= 1", "= 9")), replacement)
assert(vim.uv.fs_utime(replacement, timestamp, timestamp))
assert(vim.uv.fs_rename(replacement, target_path))
local replaced = assert(vim.uv.fs_stat(target_path))
assert(replaced.size == stat.size and vim.deep_equal(replaced.mtime, stat.mtime))
assert(item(location(target_path)).filename == target_path, "same-size/mtime replacement reused equality")
replace_target(output, true)
assert(item(location(target_path)).bufnr == source)
vim.fn.writefile(util.text_lines(output:gsub("= 1", "= 9")), target_path)
assert(item(location(target_path)).filename == target_path)
replace_target(output, true)
assert(item(location(target_path)).bufnr == source)
reads = disk_reads
api.nvim_buf_delete(target_buf, { unload = true, force = true })
assert(item(location(target_path)).bufnr == source)
assert(disk_reads == reads + 1, "unloaded target retained its comparison")

-- Unsaved source edits must be rendered, rather than compared with source disk.
refresh_source("-- unsaved source\n" .. text)
found = item(location(target_path))
assert(found.filename == target_path)
refresh_source("{{/* source-only\ncomment */}}" .. text)
found = item(location(target_path))
assert(found.bufnr == source and found.lnum == 2, "equal output did not use shifted source mapping")
refresh_source(text)

-- A dirty target and a stale loaded target cannot be assumed to be the server's
-- document. Both loaded text and disk must agree before source remapping.
replace_target("-- unsaved target\n" .. output, false)
assert(item(location(target_path)).filename == target_path)
replace_target(output, false)
vim.fn.writefile({ "-- disk changed", "local symbol = 1", "print(symbol)" }, target_path)
assert(item(location(target_path)).filename == target_path)
replace_target(output, true)

-- Another template starts unloaded: load and render it through the shared owner.
assert(vim.fn.bufnr(sources .. "/other.lua.tmpl") == -1)
local prefix = 'local label = "名🙂"; local '
local first = vim.str_utfindex(prefix, "utf-16", #prefix, false)
local raw = location(targets .. "/other.lua", first, first + 6)
raw = { targetUri = raw.uri, targetSelectionRange = raw.range, targetRange = raw.range }
found = item(raw)
local other = vim.fn.bufnr(sources .. "/other.lua.tmpl")
assert(found.bufnr == other and found.col == #"{{ if true }}" + #prefix + 1)
assert(api.nvim_get_current_buf() == source, "preparing a destination changed the current window")
util.set_buffer_text(other, "-- unsaved other source\n" .. other_text)
assert(item(raw).filename == targets .. "/other.lua")
util.set_buffer_text(other, other_text)
assert(item(raw).bufnr == other)
local other_output_buf = sessions.get(other).buf
assert(item({ uri = vim.uri_from_bufnr(other_output_buf), range = raw.targetSelectionRange }).bufnr == other)
assert(item(location(targets .. "/generated.lua", 6, 15)).filename == targets .. "/generated.lua")

-- Ordinary managed source files need no template rendering.
found = item(location(targets .. "/plain.lua", 6, 11))
assert(found.bufnr == vim.fn.bufnr(sources .. "/plain.lua") and found.col == 7)
util.set_buffer_text(found.bufnr, "-- unsaved\nlocal plain = 1\n")
assert(item(location(targets .. "/plain.lua", 6, 11)).filename == targets .. "/plain.lua")

-- Frequent unmanaged lookups reuse the path index, including deliberate misses
-- after a new source appears. Explicit path invalidation discovers it.
local before = queries
for _ = 1, 25 do
  assert(item(location(targets .. "/free.lua", 6, 10)).filename == targets .. "/free.lua")
end
assert(queries == before, "unmanaged locations repeatedly rebuilt the path index")
vim.fn.writefile({ "local free = 1" }, sources .. "/free.lua")
assert(item(location(targets .. "/free.lua", 6, 10)).filename == targets .. "/free.lua")
assert(queries == before)
cli.invalidate("paths")
assert(item(location(targets .. "/free.lua", 6, 10)).bufnr == vim.fn.bufnr(sources .. "/free.lua"))
assert(queries == before + 1)

-- Destination waits are cancellable and must discard results after source edits.
vim.fn.writefile({ "{{ if true }}local pending = 1{{ end }}" }, sources .. "/pending.lua.tmpl")
vim.fn.writefile({ "local pending = 1" }, targets .. "/pending.lua")
cli.invalidate("paths")
local original_register, pending, stopped = sessions.register, nil, 0
sessions.register = function(buf, callback, opts)
  if api.nvim_buf_get_name(buf) == sources .. "/pending.lua.tmpl" then
    pending = callback
    return function()
      stopped = stopped + 1
    end
  end
  return original_register(buf, callback, opts)
end
local get, cancel = query(location(targets .. "/pending.lua", 6, 13))
assert(pending and get() == nil)
assert(cancel)()
assert(remote_cancelled and stopped == 1 and get() == nil)
pending = nil
get = query(location(targets .. "/pending.lua", 6, 13))
assert(pending)
util.set_buffer_text(source, text .. "-- changed while waiting\n")
pending()
assert(get() == nil and stopped == 2)
refresh_source(text)
get = query(location(targets .. "/pending.lua", 6, 13))
api.nvim_buf_delete(vim.fn.bufnr(sources .. "/pending.lua.tmpl"), { force = true })
assert(
  vim.wait(1000, function()
    return get() ~= nil
  end, 5),
  "unloaded destination left navigation pending"
)
assert(get().items[1].filename == targets .. "/pending.lua" and stopped == 3)
sessions.register, cli.run = original_register, original_run
util.read_file, util.buffer_text = read_file, buffer_text
print(
  "Host navigation: target equality cache, buffer/disk/map/EOL invalidation, refresh, dirty/stale text, unloaded/unsaved sources, UTF-16 links, generated ranges, cached misses and cancellation verified"
)
