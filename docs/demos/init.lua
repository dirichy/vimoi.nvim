-- Isolated recording setup: no personal Neovim config, dotfiles, or chezmoi state.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local root = vim.fn.tempname()
for key, directory in pairs({ blink = "blink.cmp", conform = "conform.nvim", lint = "nvim-lint" }) do
  local path = vim.env["VIMOI_DEMO_" .. key:upper()] or vim.fn.stdpath("data") .. "/lazy/" .. directory
  assert(vim.fn.isdirectory(path) == 1, "missing demo dependency: " .. path)
  vim.opt.runtimepath:prepend(path)
end
vim.cmd("filetype plugin indent on")
vim.cmd("syntax enable")
vim.g.mapleader = " "
vim.opt.hidden = true
vim.opt.swapfile = false
vim.opt.backup = false
vim.opt.writebackup = false
vim.opt.shadafile = "NONE"
vim.opt.termguicolors = true
vim.opt.number = true
vim.opt.relativenumber = false
vim.opt.cursorline = true
vim.opt.hlsearch = false
vim.opt.signcolumn = "no"
vim.opt.laststatus = 3
vim.opt.showmode = false
vim.opt.showcmd = false
vim.opt.shortmess:append("I")
vim.opt.fillchars = { eob = " " }
vim.opt.scrolloff = 3
vim.opt.wrap = false
local theme = vim.env.VIMOI_DEMO_TOKYONIGHT or vim.fn.stdpath("data") .. "/lazy/tokyonight.nvim"
if vim.fn.isdirectory(theme) == 1 then
  vim.opt.runtimepath:prepend(theme)
end
require("tokyonight").setup({ style = "night" })
vim.cmd.colorscheme("tokyonight-night")
local screenkey = vim.env.VIMOI_DEMO_SCREENKEY or vim.fn.stdpath("data") .. "/lazy/screenkey.nvim"
if vim.fn.isdirectory(screenkey) == 1 then
  vim.opt.runtimepath:prepend(screenkey)
end
vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    require("screenkey").setup({
      clear_after = 1,
      log = { filepath = (vim.env.VIMOI_DEMO_LOG_DIR or root) .. "/screenkey.log" },
      keys = { ["<CR>"] = "Enter", ["<TAB>"] = "Tab", ["<BS>"] = "BS" },
    })
    require("screenkey").toggle_statusline_component()
    vim.opt.showtabline = 2
    vim.opt.tabline = "%#Comment# Keys  %#Normal#%{v:lua.require'screenkey'.get_keys()}"
    vim.api.nvim_create_autocmd("User", {
      pattern = { "ScreenkeyUpdated", "ScreenkeyCleared" },
      callback = function()
        vim.cmd.redrawtabline()
      end,
    })
  end,
})
vim.api.nvim_set_hl(0, "DemoLabel", { link = "WinBar" })
vim.opt.winbar = "%#DemoLabel# %{&filetype} / %t %{&readonly ? '[read only]' : ''}%*"
local observed = { diagnostics = {}, completion_menus = 0, visits = {} }
_G.vimoi_demo_observed = observed
vim.api.nvim_create_autocmd("DiagnosticChanged", {
  callback = function(args)
    for _, diagnostic in ipairs(args.data.diagnostics) do
      observed.diagnostics[diagnostic.message] = true
    end
  end,
})
vim.api.nvim_create_autocmd("User", {
  pattern = "BlinkCmpMenuOpen",
  callback = function()
    observed.completion_menus = observed.completion_menus + 1
  end,
})
vim.api.nvim_create_autocmd("BufEnter", {
  callback = function(args)
    observed.visits[vim.api.nvim_buf_get_name(args.buf)] = true
  end,
})
local source_root, target_root = root .. "/source", root .. "/target"
vim.fn.mkdir(source_root, "p")
vim.fn.mkdir(target_root, "p")
vim.api.nvim_create_autocmd("VimLeavePre", {
  once = true,
  callback = function()
    if vim.env.VIMOI_DEMO_LOG_DIR then
      vim.fn.writefile(vim.split(vim.fn.execute("messages"), "\n"), vim.env.VIMOI_DEMO_LOG_DIR .. "/messages.log")
    end
    vim.fn.delete(root, "rf")
  end,
})
local config = root .. "/chezmoi.toml"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(source_root),
  "destDir = " .. vim.json.encode(target_root),
  "[data]",
}, config)
local wrapper = root .. "/chezmoi"
vim.fn.writefile({
  "#!/bin/sh",
  "exec " .. vim.fn.shellescape(vim.fn.exepath("chezmoi")) .. " --persistent-state " .. vim.fn.shellescape(
    root .. "/state.boltdb"
  ) .. ' "$@"',
}, wrapper)
assert(vim.uv.fs_chmod(wrapper, 493))
dofile("docs/demos/workflow.lua")(
  { config = config, source_root = source_root, target_root = target_root },
  wrapper,
  observed
)
