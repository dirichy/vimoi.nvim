-- Setup and read-only observations for the continuous editing/merge recording.
return function(fixture, wrapper, observed)
  local api = vim.api
  local util = require("vimoi.core.util")
  local root = vim.fs.dirname(fixture.config)
  local log_root = vim.env.VIMOI_DEMO_LOG_DIR or root
  fixture.source = fixture.source_root .. "/demo.lua.tmpl"
  fixture.target = fixture.target_root .. "/demo.lua"
  fixture.include = fixture.source_root .. "/.chezmoitemplates/edit_shared.lua"
  vim.fn.mkdir(vim.fs.dirname(fixture.include), "p")
  vim.fn.writefile({ "show_block = true", "show_format = true" }, fixture.config, "a")
  vim.fn.writefile(vim.fn.readfile("docs/demos/workflow.lua.tmpl"), fixture.source)
  vim.fn.writefile({
    "-- Edit, then save to refresh the diff.",
    'local save_to_refresh_diff = "before"',
  }, fixture.include)
  local rendered = vim.system({ wrapper, "--config", fixture.config, "cat", fixture.target }, { text = true }):wait()
  assert(rendered.code == 0, rendered.stderr)
  local changed = rendered.stdout
    :gsub(
      'print%("Insert inside or after the block"%)\n',
      'print("Insert inside or after the block")\nprint("Pick a label for this insertion")\n'
    )
    :gsub('local save_to_refresh_diff = "before"', 'local save_to_refresh_diff = "after"')
  vim.fn.writefile(util.text_lines(changed), fixture.target)
  fixture.original_source = util.read_file(fixture.source)
  fixture.original_target = util.read_file(fixture.target)

  require("blink.cmp").setup({
    fuzzy = { implementation = "lua", frecency = { enabled = false } },
    keymap = { preset = "default" },
    completion = {
      documentation = { auto_show = true, auto_show_delay_ms = 0 },
      accept = { auto_brackets = { enabled = false } },
    },
    sources = {
      default = { "vimoi" },
      providers = { vimoi = { name = "Vimoi", module = "vimoi.blink" } },
    },
    cmdline = { enabled = false },
    signature = { enabled = false },
  })
  require("conform").setup({
    formatters_by_ft = { lua = { "stylua" } },
    formatters = {
      stylua = { prepend_args = { "--indent-type", "Spaces", "--indent-width", "2", "--column-width", "64" } },
    },
  })
  local lint = require("lint")
  lint.linters_by_ft = { lua = { "luacheck" } }
  lint.linters.luacheck.args = {
    "--no-config",
    "--no-default-config",
    "--formatter",
    "plain",
    "--codes",
    "--ranges",
    "--max-line-length",
    "64",
    "-",
  }
  vim.lsp.config("vimoi_demo_lua", {
    cmd = { "lua-language-server", "--logpath=" .. log_root .. "/luals", "--metapath=" .. root .. "/luals-meta" },
    filetypes = { "lua" },
    root_dir = function(_, on_dir)
      on_dir(fixture.source_root)
    end,
    capabilities = require("blink.cmp").get_lsp_capabilities(),
    settings = { Lua = { workspace = { checkThirdParty = false }, completion = { callSnippet = "Disable" } } },
  })
  vim.lsp.enable("vimoi_demo_lua")
  vim.diagnostic.config({ virtual_text = true, signs = false, update_in_insert = false })
  require("vimoi").setup({
    chezmoi_source_dir = fixture.source_root,
    chezmoi_config_path = fixture.config,
    chezmoi_executable = wrapper,
    completion = { mask = false },
    keymaps = { format = "<leader>f" },
    format = {
      formatter = function(bufnr)
        local err
        require("conform").format({ bufnr = bufnr, async = false }, function(message)
          err = message
        end)
        return err == nil, err
      end,
    },
    highlight = { template_bg = "Visual" },
  })
  vim.keymap.set("n", "<leader>e", vim.diagnostic.open_float, { desc = "Show diagnostics" })
  vim.opt.statusline = " %f %= %m %l:%c "
  vim.cmd.edit(vim.fn.fnameescape(fixture.source))
  vim.bo.shiftwidth = 2
  local source = api.nvim_get_current_buf()
  fixture.source_buf = source
  vim.g.vimoi_demo = fixture
  observed.checkpoints, observed.choices, observed.completion_docs = {}, {}, {}

  -- Recording-only emphasis for the explanatory comments.
  local note_namespace = api.nvim_create_namespace("vimoi-demo-note")
  api.nvim_set_hl(0, "VimoiDemoNote", { fg = "#e0d7ff", bg = "#36314a", bold = true })
  _G.vimoi_workflow_note = function(...)
    local patterns = { ... }
    for _, buf in ipairs({ source, vim.fn.bufnr(fixture.include) }) do
      if api.nvim_buf_is_loaded(buf) then
        api.nvim_buf_clear_namespace(buf, note_namespace, 0, -1)
        for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
          if line:match("^%s*%-%-") then
            for _, pattern in ipairs(patterns) do
              if line:find(pattern, 1, true) then
                api.nvim_buf_set_extmark(buf, note_namespace, row - 1, 0, {
                  end_col = #line,
                  hl_group = "VimoiDemoNote",
                  priority = 150,
                })
                break
              end
            end
          end
        end
      end
    end
  end

  local namespace = api.nvim_create_namespace("vimoi-merge-choice")
  local timer = assert(vim.uv.new_timer())
  local last_choice
  _G.vimoi_demo_choice_timer = timer
  timer:start(
    0,
    40,
    vim.schedule_wrap(function()
      for _, win in ipairs(api.nvim_list_wins()) do
        local buf = api.nvim_win_get_buf(win)
        if vim.bo[buf].filetype == "blink-cmp-documentation" then
          local text = util.buffer_text(buf)
          if text:find("Host completion:", 1, true) then
            observed.completion_docs.host = text
          end
        end
      end
      local marks = api.nvim_buf_get_extmarks(source, namespace, 0, -1, { details = true })
      local labels = {}
      for _, mark in ipairs(marks) do
        if mark[4].virt_text then
          labels[#labels + 1] = { row = mark[2], label = mark[4].virt_text[1][1] }
        end
      end
      local key = #labels > 0 and vim.json.encode(labels) or nil
      if key and key ~= last_choice then
        observed.choices[#observed.choices + 1] = labels
      end
      last_choice = key
    end)
  )
  -- Checkpoints only capture actual state; final verification asserts what happened.
  _G.vimoi_workflow_checkpoint = function(name)
    local views = require("vimoi.compare")
    local view = views.by_tab[api.nvim_get_current_tabpage()]
    local diff_windows = {}
    if view then
      for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        local buf = api.nvim_win_get_buf(win)
        if vim.wo[win].diff and (buf == source or buf == view.target_buf) then
          diff_windows[#diff_windows + 1] = win
        end
      end
    end
    local source_win = view and views.window(view, "source")
    local target_win = view and views.window(view, "target")
    local target = vim.fn.bufnr(fixture.target)
    observed.checkpoints[name] = {
      source = util.buffer_text(source),
      target = target ~= -1 and util.buffer_text(target) or util.read_file(fixture.target),
      diagnostics = vim.diagnostic.get(source),
      choices = #observed.choices,
      hunks = view and #view.hunks or nil,
      include = util.read_file(fixture.include),
      current_file = api.nvim_buf_get_name(0),
      current_buftype = vim.bo.buftype,
      windows = #api.nvim_tabpage_list_wins(0),
      source_visible = source_win ~= nil,
      target_visible = target_win ~= nil,
      note_marks = api.nvim_buf_get_extmarks(0, note_namespace, 0, -1, {}),
      quickfix = vim.fn.getqflist({ title = 0, items = 0, winid = 0 }),
      all_folded = #diff_windows > 0 and vim.iter(diff_windows):all(function(win)
        return api.nvim_win_call(win, function()
          return vim.fn.foldclosed(1) == 1 and vim.fn.foldclosedend(1) == api.nvim_buf_line_count(0)
        end)
      end),
      folded = source_win and api.nvim_win_call(source_win, function()
        for row = 1, api.nvim_buf_line_count(source) do
          if vim.fn.foldclosed(row) ~= -1 then
            return true
          end
        end
        return false
      end),
    }
  end
end
