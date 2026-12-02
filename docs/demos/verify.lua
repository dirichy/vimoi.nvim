local ok, result = xpcall(function()
  if _G.vimoi_demo_choice_timer then
    _G.vimoi_demo_choice_timer:stop()
    _G.vimoi_demo_choice_timer:close()
    _G.vimoi_demo_choice_timer = nil
  end
  -- Run after the tape's actual keystrokes, before quitting. No fixture mutations.
  local demo = vim.env.VIMOI_DEMO or "preview"
  local fixture = vim.g.vimoi_demo
  local observed = _G.vimoi_demo_observed
  local view = require("vimoi.compare").current()
  local source_buf = fixture.source_buf or vim.fn.bufnr(fixture.source)
  assert(vim.api.nvim_buf_is_loaded(source_buf), "source is no longer loaded")
  local source = table.concat(vim.api.nvim_buf_get_lines(source_buf, 0, -1, false), "\n")
  assert(vim.v.errmsg == "" or (demo == "cancel" and vim.v.errmsg == "vimoi preview: command cancelled"), vim.v.errmsg)
  if demo == "format" then
    local original = table.concat(vim.fn.readfile(fixture.source), "\n")
    local host_lines = {
      "local servers = {",
      '  "lua_ls",',
      '  "pyright",',
      '  "ruff",',
      '  "bashls",',
      '  "yamlls",',
      '  "jsonls",',
      '  "html",',
      '  "cssls",',
      "}",
      "vim.lsp.enable(servers)",
    }
    local expected_lines = {
      "-- One key: gotmpl + Lua formatting",
      "-- Space f: format | u: undo | Ctrl-r: redo",
      "{{- if .name }}",
      '  {{- if eq .chezmoi.os "linux" }}',
      '    {{- if ne .name "" }}',
      "-- Host: {{ .name }}",
    }
    vim.list_extend(expected_lines, host_lines)
    vim.list_extend(expected_lines, { "    {{- end }}", "  {{- end }}", "{{- end }}" })
    local expected = table.concat(expected_lines, "\n")
    assert(source == expected, "combined formatting did not produce the expected tags and Lua")
    assert(
      vim.deep_equal(observed.format_states, { original, expected, original, expected }),
      "combined format / one-step undo / redo states were not observed"
    )
    assert(source:find("{{ .name }}", 1, true), "formatting replaced the dynamic expression")
    assert(vim.bo[source_buf].modified, "formatting saved source")
    assert(view and view.preview and not view.loading, "format preview is not ready")
    local output = require("vimoi.core.util").buffer_text(view.target_buf)
    assert(output ~= fixture.format_output, "host formatting did not change rendered output")
    local output_lines = {
      "-- One key: gotmpl + Lua formatting",
      "-- Space f: format | u: undo | Ctrl-r: redo",
      "-- Host: workstation",
    }
    vim.list_extend(output_lines, host_lines)
    local expected_output = table.concat(output_lines, "\n") .. "\n"
    assert(output == expected_output, "preview did not reflect host formatting or gotmpl formatting changed output")
    assert(output:find("-- Host: workstation", 1, true), "preview lost the rendered template value")
    assert(require("vimoi.core.util").buffer_text(view.source_buf) == source .. "\n")
    assert(table.concat(vim.fn.readfile(fixture.source), "\n") == original, "disk source changed")
  elseif demo == "navigation" then
    for _, name in ipairs({
      fixture.target_root .. "/app.yaml",
      fixture.source_root .. "/notes.txt",
      fixture.source_root .. "/.chezmoitemplates/settings.yaml",
    }) do
      assert(observed.visits[name], "navigation did not visit " .. name)
    end
    local target_buf = vim.fn.bufnr(fixture.target_root .. "/app.yaml")
    assert(source:find("unsaved source note", 1, true) and vim.bo[source_buf].modified)
    assert(
      table.concat(vim.api.nvim_buf_get_lines(target_buf, 0, -1, false), "\n"):find("unsaved target note", 1, true)
    )
    assert(vim.bo[target_buf].modified, "toggle saved the target")
    assert(vim.g.loaded_matchup == 1, "real vim-matchup was not loaded")
    assert(observed.matches[12] and observed.matches[14], "% did not visit else/end")
  elseif demo == "plain" then
    local target_buf = vim.fn.bufnr(fixture.target_root .. "/.zshrc")
    assert(vim.bo[source_buf].filetype == "zsh", "target filetype was not detected")
    assert(source == table.concat(vim.api.nvim_buf_get_lines(target_buf, 0, -1, false), "\n"))
    assert(source:find("unsaved target note", 1, true) and not source:find("unsaved source note", 1, true))
    assert(vim.bo[source_buf].modified and vim.bo[target_buf].modified, "plain write-back saved a buffer")
    assert(table.concat(vim.fn.readfile(fixture.source), "\n"):find("EDITOR=nvim", 1, true), "source was saved")
    assert(not view and vim.wo.diff, "plain files did not use native diff")
  elseif demo == "buffers" then
    assert(view and view.buffer_pair and not view.loading, "scratch diff is not ready")
    assert(vim.api.nvim_buf_get_name(source_buf) == "" and vim.api.nvim_buf_get_name(view.target_buf) == "")
    assert(source == "name: {{ .name | quote }}\ntheme: dark", "scratch ReAdd lost the expression or static edit")
    local source_pos = vim.api.nvim_win_get_position(view.source_win)
    local target_pos = vim.api.nvim_win_get_position(view.target_win)
    assert(source_pos[1] < target_pos[1] and source_pos[2] == target_pos[2], "diff is not horizontal")
  elseif demo == "cancel" then
    assert(_G.vimoi_demo_cancel_job and _G.vimoi_demo_cancel_job.cancelled, "slow render was not cancelled")
    assert(view and view.preview and not view.loading, "preview did not recover after cancellation")
    assert(not source:find("sleep", 1, true), "slow function was not removed")
    assert(table.concat(vim.api.nvim_buf_get_lines(view.target_buf, 0, -1, false), "\n"):find("theme: dark", 1, true))
    assert(
      table.concat(vim.fn.readfile(fixture.source), "\n"):find("theme: light", 1, true),
      "cancellation saved source"
    )
  elseif demo == "completion" then
    assert(observed.completion_menus >= 5, "not all five completion menus opened")
    assert(source:find(".name", 1, true) and source:find("quoted: {{ quote .name }}", 1, true))
    assert(#vim.diagnostic.get(source_buf) == 0, "completed source still has errors")
    assert(source:find("$greeting", 1, true) and source:find('"settings.yaml"', 1, true))
    assert(source:find("{{%-? if ") and source:find("{{%-? end }}"), "block snippet did not expand")
  elseif demo == "diagnostics" then
    assert(
      vim.iter(vim.tbl_keys(observed.diagnostics)):any(function(message)
        return message:find("[gotmpl]", 1, true) ~= nil
      end),
      "template diagnostic was not displayed"
    )
    assert(observed.host_lines[3], "LuaLS diagnostic did not project to the edited source line")
    assert(#observed.hovers > 0, "host hover documentation was not displayed")
    assert(observed.completion_menus >= 1, "host blink completion menu never opened")
    assert(
      source:find("local message = string.lower(name)", 1, true),
      "host function completion did not preserve its argument"
    )
    assert(source:find("{{ .name | quote }}", 1, true), "host completion changed the template expression")
    assert(vim.bo[source_buf].modified, "completion unexpectedly saved source")
    assert(#vim.diagnostic.get(source_buf) == 0, "completed source still has diagnostics")
    local disk_source = table.concat(vim.fn.readfile(fixture.source), "\n")
    assert(
      disk_source:find("local message = string.upper(name)", 1, true) and disk_source ~= source,
      "demo changed the disk fixture"
    )
    local state = require("vimoi.render").get(source_buf)
    local clients = vim.lsp.get_clients({ bufnr = state.buf, name = "vimoi_demo_lua" })
    assert(#clients == 1 and clients[1].initialized, "real host LuaLS was not attached")
    assert(#vim.lsp.get_clients({ bufnr = source_buf }) == 0, "LuaLS attached to the template instead of output")
  elseif demo == "diff" or demo == "readd" then
    assert(view and not view.preview and not view.loading, "file diff is not ready")
    if demo == "diff" then
      assert(observed.choice_labels and vim.tbl_count(observed.choice_labels) == 3, "source labels were not shown")
      assert(observed.choice_preview, "fixed hunk header was not shown")
      assert(observed.choice_applied, "label selection did not apply the insertion before undo")
      local target = table.concat(vim.api.nvim_buf_get_lines(view.target_buf, 0, -1, false), "\n")
      assert(target:find("theme: light", 1, true), "do did not get rendered source into target")
      assert(target:find("search: true", 1, true) and not source:find("search: true", 1, true), "insertion undo failed")
    else
      assert(source:find("notifications: false", 1, true))
      assert(source:find("{{ .name | quote }}", 1, true), "dynamic expression was lost")
      local quickfix = vim.fn.getqflist({ title = 0, context = 0, items = 0, winid = 0 })
      assert(
        quickfix.title == "Vimoi re-add" and quickfix.context.source == source_buf and #quickfix.items == 1,
        "unresolved dynamic edit was not listed in quickfix"
      )
      assert(quickfix.winid ~= 0, "unresolved quickfix list is not open")
      assert(quickfix.items[1].bufnr == source_buf and quickfix.items[1].lnum == 2)
      assert(
        vim.api.nvim_get_current_buf() == source_buf and vim.api.nvim_win_get_cursor(0)[1] == 2,
        "quickfix Enter did not jump to the source expression"
      )
    end
  else
    assert(view and view.preview and not view.loading, "preview is not ready")
    local output = table.concat(vim.api.nvim_buf_get_lines(view.target_buf, 0, -1, false), "\n")
    if demo == "dependencies" then
      assert(output:find('name: "laptop"', 1, true) and output:find("theme: dark", 1, true), output)
    elseif demo == "injection" or demo == "disabled" then
      assert(require("vimoi").config.highlight.mode == demo)
      assert(source:find("{{ if false }}", 1, true) and not output:find("features:", 1, true))
      assert(vim.bo[source_buf].filetype == "gotmpl", "template highlighting was lost")
    elseif demo == "highlighting" then
      assert(require("vimoi").config.highlight.mode == "rendered")
      assert(require("vimoi").config.highlight.template_bg == "Visual")
      assert(source:find("{{ if true }}", 1, true), "undo did not restore the highlighted branch")
      assert(output:find("features:", 1, true), "restored branch is absent from rendered output")
    elseif demo == "preview" then
      assert(output:find("theme: dark", 1, true) and output:find("features:", 1, true))
    end
  end
  if demo == "diff" or demo == "preview" or demo == "readd" then
    for _, side in ipairs({ "source", "output" }) do
      assert(observed.scroll[side] and observed.scroll[side].moved, side .. " scroll did not move its peer viewport")
    end
  end
  local result = {
    demo = demo,
    scroll = observed.scroll,
    background = ("#%06x"):format(vim.api.nvim_get_hl(0, { name = "Normal", link = false }).bg),
    verified = true,
    source = source,
    completion_menus = observed.completion_menus,
    diagnostics = vim.tbl_keys(observed.diagnostics),
    host_lines = vim.tbl_keys(observed.host_lines or {}),
    visits = vim.tbl_keys(observed.visits),
    matches = vim.tbl_keys(observed.matches),
    format_states = observed.format_states,
    hovers = observed.hovers,
    choice_labels = observed.choice_labels,
    choice_preview = observed.choice_preview,
    choice_applied = observed.choice_applied,
    quickfix = demo == "readd" and vim.fn.getqflist({ title = 0, items = 0 }) or nil,
  }
  return result
end, debug.traceback)
if not ok then
  result = { verified = false, error = result, observed = _G.vimoi_demo_observed }
end
local result_path = assert(vim.env.VIMOI_DEMO_RESULT, "record through docs/demos/build.py")
vim.fn.writefile({ vim.json.encode(result) }, result_path)
