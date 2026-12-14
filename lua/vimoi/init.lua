local M = {}

-- Shared by default keymaps, view bindings and fold-command validation.
M.fold_commands = {
  fold_open = "zo",
  fold_close = "zc",
  fold_toggle = "za",
  fold_open_recursive = "zO",
  fold_close_recursive = "zC",
  fold_toggle_recursive = "zA",
  fold_open_all = "zR",
  fold_close_all = "zM",
}

local defaults = {
  chezmoi_executable = "chezmoi",
  chezmoi_config_path = nil,
  chezmoi_source_dir = nil,
  split = "vertical",
  files = { path = "target" },
  watch = {
    buffer_write_fallback = "auto",
  },
  render = {
    validate = true,
    debounce = 500,
  },
  format = { gotmpl = true, formatter = false, mode = "atomic", format_on_save = false },
  lsp = {
    definition = "select",
    declaration = "select",
    type_definition = "select",
    implementation = "select",
    references = "quickfix",
    document_symbol = "loclist",
  },
  completion = {
    enabled = true,
    host = true,
    mask = "hint",
  },
  diagnostics = {
    enabled = true,
    host = true,
  },
  highlight = {
    mode = "rendered",
    template_bg = "NormalFloat",
  },
  ---@type VimoiKeymaps
  keymaps = vim.tbl_extend("force", M.fold_commands, {
    cancel_command = false,
    diff = false,
    preview = false,
    refresh = false,
    toggle = false,
    files = false,
    format = false,
    hover = "K",
    goto_file = "gf",
    goto_file_line = "gF",
    diff_get = "do",
    diff_put = "dp",
    diff_get_all = "dO",
    diff_put_all = "dP",
  }),
}

M.config = vim.deepcopy(defaults)

---Configure vimoi.nvim.
---@class VimoiKeymaps
---@field cancel_command? string|false
---@field diff? string|false
---@field preview? string|false
---@field refresh? string|false
---@field toggle? string|false
---@field files? string|false
---@field format? string|false
---@field hover? string|false
---@field goto_file? string|false
---@field goto_file_line? string|false
---@field diff_get? string|false
---@field diff_put? string|false
---@field diff_get_all? string|false
---@field diff_put_all? string|false
---@field fold_open? string|false
---@field fold_close? string|false
---@field fold_toggle? string|false
---@field fold_open_recursive? string|false
---@field fold_close_recursive? string|false
---@field fold_toggle_recursive? string|false
---@field fold_open_all? string|false
---@field fold_close_all? string|false

---@class VimoiConfig
---@field chezmoi_executable? string
---@field chezmoi_config_path? string
---@field chezmoi_source_dir? string
---@field split? "vertical"|"horizontal" Orientation for newly created diff/preview splits.
---@field files? { path?: "target"|"source" } Picker labels; selection always opens source.
---@field watch? VimoiWatchOptions
---@field render? { validate?: boolean, debounce?: integer }
---@field format? VimoiFormatConfig
---@field lsp? table<string, "select"|"quickfix"|"loclist"> Host LSP result presentation by action.
---@field completion? { enabled?: boolean, host?: boolean, mask?: "hint"|boolean|fun(key: string): boolean }
---@field diagnostics? { enabled?: boolean, host?: boolean }
---@field highlight? { mode?: "injection"|"rendered"|"disabled", template_bg?: string|{ dark: string, light: string } }
---@field keymaps? VimoiKeymaps|false

---@param opts? VimoiConfig
M.setup = require("vimoi.core.util").once(function(opts)
  if vim.fn.has("nvim-0.11") == 0 then
    error("vimoi.nvim requires Neovim 0.11 or newer")
  end
  vim.validate("opts", opts, "table", true)
  for _, name in ipairs({ "diff", "session" }) do
    if opts and rawget(opts, name) ~= nil then
      error(name .. " configuration has moved to render; use render = { validate = true/false }", 0)
    end
  end
  assert(
    not opts or rawget(opts, "readd") == nil,
    "readd was removed; use vimoi.api.get_all()/put_all() with per-call mode"
  )
  local config = vim.tbl_deep_extend("force", vim.deepcopy(defaults), opts or {})
  -- Reject bad public settings before one-time CLI/watch/keymap initialization.
  vim.validate("chezmoi_executable", config.chezmoi_executable, "string")
  vim.validate("chezmoi_config_path", config.chezmoi_config_path, "string", true)
  vim.validate("chezmoi_source_dir", config.chezmoi_source_dir, "string", true)
  assert(config.chezmoi_source_dir ~= "", "chezmoi_source_dir must not be empty")
  assert(config.chezmoi_config_path ~= "", "chezmoi_config_path must not be empty")
  for _, name in ipairs({ "completion", "diagnostics" }) do
    vim.validate(name, config[name], "table")
    vim.validate(name .. ".enabled", config[name].enabled, "boolean")
  end
  require("vimoi.editor.format").validate(config.format)
  vim.validate("lsp", config.lsp, "table")
  for name, mode in pairs(config.lsp) do
    assert(defaults.lsp[name] ~= nil, "unknown lsp action: " .. tostring(name))
    assert(
      mode == "select" or mode == "quickfix" or mode == "loclist",
      "lsp." .. name .. " must be select, quickfix or loclist"
    )
  end
  assert(config.format.buf == nil, "format.buf is only supported per call")
  vim.validate("completion.host", config.completion.host, "boolean")
  local mask = config.completion.mask
  assert(
    mask == "hint" or type(mask) == "boolean" or type(mask) == "function",
    "completion.mask must be hint, a boolean or a function"
  )
  vim.validate("diagnostics.host", config.diagnostics.host, "boolean")
  vim.validate("highlight", config.highlight, "table")
  assert(
    config.highlight.mode == "injection" or config.highlight.mode == "rendered" or config.highlight.mode == "disabled",
    "highlight.mode must be injection, rendered or disabled"
  )
  vim.validate("files", config.files, "table")
  assert(config.files.path == "target" or config.files.path == "source", "files.path must be target or source")
  vim.validate("render", config.render, "table")
  vim.validate("render.validate", config.render.validate, "boolean")
  vim.validate("render.debounce", config.render.debounce, "number")
  assert(
    config.render.debounce >= 0 and config.render.debounce == math.floor(config.render.debounce),
    "render.debounce must be a non-negative integer"
  )
  vim.validate("watch", config.watch, "table")
  local fallback = config.watch.buffer_write_fallback
  assert(fallback == "auto" or type(fallback) == "boolean", "watch.buffer_write_fallback must be auto, true or false")
  if config.keymaps ~= false then
    vim.validate("keymaps", config.keymaps, "table")
    for name, key in pairs(config.keymaps) do
      assert(defaults.keymaps[name] ~= nil, "unknown keymap: " .. tostring(name))
      assert(type(key) == "string" or key == false, "keymaps." .. name .. " must be a string or false")
    end
  end
  assert(config.split == "vertical" or config.split == "horizontal", "split must be vertical or horizontal")
  if config.keymaps == false then
    config.keymaps = {}
    for name in pairs(defaults.keymaps) do
      config.keymaps[name] = false
    end
  end
  local util = require("vimoi.core.util")
  local home = vim.env.HOME or vim.uv.os_homedir()
  local data_home = vim.env.XDG_DATA_HOME
  if not data_home or data_home == "" then
    data_home = vim.fs.joinpath(home, ".local", "share")
  end
  local config_home = vim.env.XDG_CONFIG_HOME
  if not config_home or config_home == "" then
    config_home = vim.fs.joinpath(home, ".config")
  end
  config.chezmoi_source_dir = util.normalize_path(config.chezmoi_source_dir or vim.fs.joinpath(data_home, "chezmoi"))
  local config_path =
    util.normalize_path(config.chezmoi_config_path or vim.fs.joinpath(config_home, "chezmoi", "chezmoi.toml"))
  if config.chezmoi_config_path then
    config.chezmoi_config_path = config_path
  end
  local cli = require("vimoi.core.cli")
  cli.setup(config.chezmoi_executable, config_path, config.chezmoi_source_dir)
  M.config = config
  require("vimoi.editor.filetype").setup(cli.source_root)
  require("vimoi.editor.lazyload").setup()
  require("vimoi.api").register()
end, { repeat_error = "vimoi is already configured; restart Neovim to change options" })

return M
