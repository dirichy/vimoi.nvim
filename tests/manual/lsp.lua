-- 从任意目录启动：
-- nvim -n -i NONE -u /home/dirichy/vimoi.nvim/tests/manual/lsp.lua
-- 需要 Neovim 0.11+、chezmoi、lua-language-server、gotmpl/lua parser 和 blink.cmp。
-- blink 默认使用现有的 data/lazy/blink.cmp，可用 VIMOI_TEST_BLINK 指定其他路径。
-- 每次启动创建独立临时目录，退出后保留文件和日志；不读取个人 chezmoi 配置。
local api = vim.api
local repo = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2))))
vim.opt.runtimepath:prepend(repo)
vim.cmd("runtime ftdetect/vimoi.lua")
for _, executable in ipairs({ "chezmoi", "lua-language-server" }) do
  assert(vim.fn.executable(executable) == 1, "请先安装 " .. executable)
end
for _, language in ipairs({ "gotmpl", "lua" }) do
  local ok, parser = pcall(vim.treesitter.language.add, language)
  assert(ok and parser, "请先安装 " .. language .. " Tree-sitter parser")
end
local blink = vim.env.VIMOI_TEST_BLINK or vim.fn.stdpath("data") .. "/lazy/blink.cmp"
assert(vim.fn.isdirectory(blink) == 1, "请安装 blink.cmp，或用 VIMOI_TEST_BLINK 指定路径")
vim.opt.runtimepath:prepend(blink)
vim.cmd("filetype plugin indent on")
vim.cmd("syntax enable")
vim.g.mapleader = " "
vim.opt.number = true
vim.opt.signcolumn = "yes"
vim.opt.termguicolors = true
vim.opt.hidden = true
vim.opt.swapfile = false
vim.opt.shadafile = "NONE"
vim.opt.expandtab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.opt.updatetime = 300

local root = assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/vimoi-lsp-XXXXXX"))
local source, target = root .. "/source", root .. "/target"
vim.fn.mkdir(source, "p")
vim.fn.mkdir(target, "p")
local config, wrapper = root .. "/chezmoi.toml", root .. "/chezmoi"
vim.fn.writefile({
  "sourceDir = " .. vim.json.encode(source),
  "destDir = " .. vim.json.encode(target),
  "[data]",
  'user = "Alice"',
  "enabled = true",
}, config)
vim.fn.writefile({
  "#!/bin/sh",
  "exec " .. vim.fn.shellescape(vim.fn.exepath("chezmoi")) .. " --persistent-state " .. vim.fn.shellescape(
    root .. "/state.boltdb"
  ) .. ' "$@"',
}, wrapper)
assert(vim.uv.fs_chmod(wrapper, 493))

local template = source .. "/dot_lsp.lua.tmpl"
local loops = source .. "/dot_loops.lua.tmpl"
vim.fn.writefile(
  vim.split(
    [=[
-- 手动测试：等 LuaLS 启动、诊断出现后再操作。
-- K 文档/tag 预览；gd 定义；grr 引用；grn 重命名；gra code action。
-- 插入模式 <C-s> 签名；<C-space> 补全，<C-y> 接受。
-- <Space>p 预览；<Space>f 格式化；u 撤销；<Space>e 查看诊断。
-- <Space>ih / <Space>st 切换 hints / semantic tokens（本配置已开启）。
-- <Space>h / <Space>H 高亮/清除符号；gO 大纲。
-- :next / :previous 切换循环模板；:lua print(vim.g.vimoi_manual.root) 查看日志目录。
-- 在 greet 调用处测试定义、引用、rename；helper.double 可跳转外部 Lua 文件。
-- unused / missing_name 的诊断可用于测试 gra（具体 action 由 LuaLS 提供）。
{{ if .enabled }}
local helper = require("helper")

---@param name string
---@return string
local function greet(name)
  return string.format("Hello, %s!", name)
end

local user = {{ .user | quote }}
local answer = helper.double(21)
local prefix = "中文🙂"; print(greet(user), prefix, answer)
local unused = 42
print(missing_name)

-- 在下面的 print(dynamic_name) 上 rename，预期整项拒绝，因为声明来自生成内容。
local {{ "dynamic_name" }} = 1
print(dynamic_name)
{{ end }}
]=],
    "\n",
    { trimempty = true }
  ),
  template
)
vim.fn.writefile(
  vim.split(
    [=[
-- 循环体只写一份，渲染两次：定义/引用结果应去重。
-- 在 double 的调用处测试 gd / grr；在循环的 dot 标签上按 K 预览当前值。
{{ range list "one" "two" }}
do
  local label = "{{ . }}"
  local function double(value)
    return value * 2
  end
  print(label, double(21))
end
{{ end }}

-- 未执行的分支没有宿主查询结果。
{{ if false }}
print(hidden_symbol)
{{ end }}
]=],
    "\n",
    { trimempty = true }
  ),
  loops
)
vim.fn.writefile({
  "local M = {}",
  "---@param value number",
  "---@return number",
  "function M.double(value)",
  "  return value * 2",
  "end",
  "return M",
}, target .. "/helper.lua")

require("blink.cmp").setup({
  fuzzy = { implementation = "lua", frecency = { enabled = false } },
  keymap = { preset = "default" },
  completion = { accept = { auto_brackets = { enabled = false } } },
  sources = {
    default = { "vimoi" },
    providers = { vimoi = { name = "Vimoi", module = "vimoi.blink" } },
  },
  cmdline = { enabled = false },
  signature = { enabled = false },
})
vim.lsp.config("vimoi_manual_lua", {
  cmd = { "lua-language-server", "--logpath=" .. root .. "/luals", "--metapath=" .. root .. "/luals-meta" },
  filetypes = { "lua" },
  root_dir = function(_, on_dir)
    on_dir(root)
  end,
  capabilities = require("blink.cmp").get_lsp_capabilities(),
  settings = {
    Lua = {
      runtime = { version = "LuaJIT" },
      workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME .. "/lua" } },
      hint = { enable = true, paramName = "All", paramType = true, setType = true },
      semantic = { enable = true },
      format = { enable = true },
    },
  },
})
vim.lsp.enable("vimoi_manual_lua")
require("vimoi").setup({
  chezmoi_source_dir = source,
  chezmoi_config_path = config,
  chezmoi_executable = wrapper,
  render = { debounce = 150 },
  keymaps = { format = "<leader>f", preview = "<leader>p" },
  format = {
    formatter = function(buf)
      vim.lsp.buf.format({ bufnr = buf, async = false, name = "vimoi_manual_lua", timeout_ms = 10000 })
    end,
  },
})
vim.diagnostic.config({ virtual_text = true })
local lsp = require("vimoi.lsp")
vim.keymap.set("n", "K", lsp.hover)
vim.keymap.set("n", "gd", lsp.definition)
vim.keymap.set("n", "gD", lsp.declaration)
vim.keymap.set("n", "grt", lsp.type_definition)
vim.keymap.set("n", "gri", lsp.implementation)
vim.keymap.set("n", "grr", lsp.references)
vim.keymap.set("n", "grn", lsp.rename)
vim.keymap.set({ "n", "x" }, "gra", lsp.code_action)
vim.keymap.set("n", "gO", lsp.document_symbol)
vim.keymap.set("i", "<C-s>", lsp.signature_help)
vim.keymap.set("n", "<leader>h", lsp.document_highlight)
vim.keymap.set("n", "<leader>H", lsp.clear_references)
vim.keymap.set("n", "<leader>e", vim.diagnostic.open_float)
vim.keymap.set("n", "<leader>ih", function()
  lsp.inlay_hint.enable(not lsp.inlay_hint.is_enabled())
end)
vim.keymap.set("n", "<leader>st", function()
  lsp.semantic_tokens.enable(not lsp.semantic_tokens.is_enabled())
end)
vim.g.vimoi_manual = { root = root, template = template, loops = loops, helper = target .. "/helper.lua" }
api.nvim_create_autocmd("VimEnter", {
  once = true,
  nested = true,
  callback = function()
    vim.cmd.args({ template, loops })
    lsp.inlay_hint.enable(true)
    lsp.semantic_tokens.enable(true)
    vim.notify("Vimoi LSP manual: " .. root .. "\n测试说明在模板顶部；等待 LuaLS 初始化后操作。")
  end,
})
