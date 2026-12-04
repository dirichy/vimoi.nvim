-- Validate the same TUI session before quitting; observation is read-only.
local fixture, observed = vim.g.vimoi_demo, _G.vimoi_demo_observed
local ok, result = xpcall(function()
  if _G.vimoi_demo_choice_timer then
    _G.vimoi_demo_choice_timer:stop()
    _G.vimoi_demo_choice_timer:close()
    _G.vimoi_demo_choice_timer = nil
  end
  local api = vim.api
  local util = require("vimoi.core.util")
  local points = observed.checkpoints
  local source = fixture.source_buf
  local view = assert(require("vimoi.compare").by_tab[api.nvim_get_current_tabpage()], "final diff was closed")
  local function point(name)
    return assert(points[name], "missing checkpoint: " .. name)
  end
  local long = point("long_line")
  assert(
    vim.iter(long.diagnostics):any(function(diagnostic)
      return diagnostic.code == "631"
        and diagnostic.source == "luacheck"
        and diagnostic.severity == vim.diagnostic.severity.WARN
        and diagnostic.message:find("[host:lua]", 1, true)
    end),
    "real line-length warning was not projected to source"
  )
  local formatted = point("formatted")
  assert(#formatted.diagnostics == 0, "formatting did not clear diagnostics")
  assert(formatted.choices == 0, "first formatting unexpectedly opened a choice")
  assert(formatted.source:find('local format_me = {\n  "format",\n  "host",', 1, true), "long table was not formatted")
  assert(formatted.source:find("  {{- if .show_format }}", 1, true), "template tags were not formatted")
  assert(observed.completion_menus >= 1, "host completion menu was not shown")
  assert(observed.completion_docs.host, "host LSP completion documentation was not shown")
  assert(formatted.source:find('complete_host("host")', 1, true), "host completion did not preserve its argument")
  local opened, put, choice = point("opened"), point("put"), point("choice")
  assert(opened.hunks == 3 and put.hunks == 2, "dp did not transfer exactly one source hunk")
  assert(put.target ~= opened.target and put.source == opened.source)
  assert(put.target:find('local format_me = {\n  "format",\n  "host",', 1, true))
  assert(choice.choices == 1 and choice.hunks == 1, "single choice did not complete")
  assert(choice.source:find('print("Pick a label for this insertion")', 1, true))
  assert(point("put_folded").folded, "resolved static context was not folded")
  assert(point("choice_folded").folded, "resolved choice context was not folded")
  local rejected = point("rejected")
  assert(rejected.hunks == 1 and rejected.source == choice.source)
  assert(rejected.choices == 1, "unexpected extra choice")
  local quickfix = rejected.quickfix
  assert(rejected.current_buftype == "quickfix" and quickfix.winid ~= 0, "dynamic rejection did not focus quickfix")
  assert(quickfix.title == "Vimoi diff" and #quickfix.items == 1)
  local issue = quickfix.items[1]
  assert(issue.bufnr == source and issue.text:find("dynamic", 1, true))
  assert(util.text_lines(rejected.source)[issue.lnum]:find("includeTemplate", 1, true), "quickfix missed include")
  assert(point("jump").current_file == fixture.include, "gf did not open the included file")
  assert(point("jump").windows == 2, "gf opened an extra window")
  assert(observed.visits[fixture.include], "include file was never visited")
  local final = point("final")
  assert(
    final.include == '-- Edit, then save to refresh the diff.\nlocal save_to_refresh_diff = "after"\n',
    "included file was not saved"
  )
  assert(final.current_file == fixture.include, "demo did not end in the saved include")
  assert(#final.note_marks == 1, "include instruction was not emphasized")
  assert(final.hunks == 0 and #view.hunks == 0, "include change did not automatically clear the diff")
  assert(final.windows == 2 and not final.source_visible and final.target_visible, "include replaced the diff layout")
  assert(final.all_folded, "completed target diff was not fully folded")
  assert(final.target == put.target, "target changed after the static put")
  assert(util.buffer_text(view.target_buf) == assert(require("vimoi.render").snapshot(source)).output)
  assert(util.read_file(fixture.source) == fixture.original_source, "main template was saved")
  assert(util.read_file(fixture.target) == fixture.original_target, "target was saved")
  assert(vim.bo[source].modified and vim.bo[view.target_buf].modified)
  local state = require("vimoi.render").get(source)
  local clients = vim.lsp.get_clients({ bufnr = state.buf, name = "vimoi_demo_lua" })
  assert(#clients == 1 and clients[1].initialized, "real host LuaLS was not attached")
  assert(#vim.lsp.get_clients({ bufnr = source }) == 0, "LuaLS attached to the template")
  return {
    verified = true,
    demo = "workflow",
    source = util.buffer_text(source),
    target = util.buffer_text(view.target_buf),
    checkpoints = points,
    choices = observed.choices,
    quickfix = quickfix,
    completion_menus = observed.completion_menus,
    completion_docs = observed.completion_docs,
    diagnostics = vim.tbl_keys(observed.diagnostics),
    visits = vim.tbl_keys(observed.visits),
  }
end, debug.traceback)
if not ok then
  result = { verified = false, error = result, observed = observed }
end
local result_path = assert(vim.env.VIMOI_DEMO_RESULT, "use docs/demos/build.py")
vim.fn.writefile({ vim.json.encode(result) }, result_path)
