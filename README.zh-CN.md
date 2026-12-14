# vimoi.nvim

在 Neovim 中像编辑普通源代码一样编辑 [chezmoi](https://www.chezmoi.io/) 模板。

- **[编辑模板](#编辑模板)**：在保留模板语法的同时，使用宿主语言的高亮、补全、诊断、hover 和格式化。
- **[合并修改](#比较与合并修改)**：比较模板渲染结果与实际文件，在两者之间双向传递修改，而不破坏模板表达式。
- **[实时预览](#预览与导航)**：直接查看未保存的模板将生成什么内容。

[English](README.md) · [中文帮助](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html)

> 项目处于 alpha 阶段，API 和行为可能变化。目前在 Linux 上测试。

下面的演示从编辑和格式化一份 Lua 模板开始，随后合并实际文件中的修改，直到两侧不再存在差异。

![编辑、格式化与合并模板](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.webp)

[高清 MP4](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4) · [演示剧本](docs/demos/storyboard.md)

## 快速开始

需要 Neovim 0.11+ 和 [chezmoi](https://www.chezmoi.io/) 2.x。

使用 [lazy.nvim](https://github.com/folke/lazy.nvim) 安装：

```lua
{
  "dirichy/vimoi.nvim",
  lazy = false,
  opts = {},
}
```

使用其他插件管理器时，安装后调用 [require("vimoi").setup()](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.setup%28%29) 即可。

Vimoi 自动识别[标准 chezmoi 路径](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-setup)，无需额外配置。推荐安装 gotmpl Treesitter parser，以启用[模板格式化](#格式化)、[语法感知补全](#补全)和[块匹配](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation)。如果使用 [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter)，可以执行：

```vim
:TSInstall gotmpl
```

通过 [:VimoiFiles](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiFiles) 选择一个受 chezmoi 管理的文件，然后使用：

- [:VimoiToggle](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiToggle) 在模板与实际文件之间切换。
- [:VimoiDiff](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiDiff) 比较模板输出与实际文件。
- [:VimoiPreview](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiPreview) 查看模板的实时渲染结果。

这些操作无需配置额外的按键或语言工具。日常使用的配置示例见[推荐配置](#推荐配置)。

## 比较与合并修改

使用 chezmoi 管理配置文件时，有时直接修改实际文件比编辑模板更方便。但如果文件由模板生成，`chezmoi re-add` 无法将这些修改带回模板，普通 diff 也无法区分真正的修改与模板表达式产生的差异。

Vimoi 提供了一种不同的方式：**比较渲染结果，但编辑模板源码。**

### 模板感知 Diff

执行 [:VimoiDiff](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiDiff)，在两个窗口中分别查看模板源码（source）和实际文件（target）。

模板表达式不会仅仅因为与其渲染结果不同而被标记为差异。两侧均可直接编辑，diff 随修改更新，也可以使用熟悉的 `[c`、`]c` 和折叠键浏览差异。

### 双向传递修改

在 diff 中使用以下按键：

| 按键 | 操作 |
| --- | --- |
| [do](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.get_hunk%28%29) | 从另一侧取回当前 hunk |
| [dp](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.put_hunk%28%29) | 将当前 hunk 送到另一侧 |
| [dO](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.get_all%28%29) | 取回全部剩余修改 |
| [dP](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.put_all%28%29) | 送出全部剩余修改 |

操作方向始终相对于当前窗口。

将修改送到 target 时，Vimoi 使用渲染后的文本；将修改带回 source 时，则修改模板中的静态内容，保留原有的模板表达式和控制结构。

例如，模板中有以下内容：

```gotmpl
local home = {{ .chezmoi.homeDir | quote }}
local timeout = 30
```

如果实际文件中的 `timeout` 被改为 `60`，可以通过 diff 将这个修改带回模板，而不影响 `home` 的模板表达式。

所有传递操作只修改 buffer，不会自动保存文件或执行 `chezmoi apply`。

### 处理歧义与动态内容

实际文件中的修改并不总是唯一对应于模板中的某个位置。例如，在下面这段模板的输出末尾新增一行代码：

```gotmpl
{{ if .enabled }}
print("Enabled")
{{ end }}
```

新增内容既可以放在 `if` 块内，也可以放在块外。两种修改都可能产生相同的当前输出，但在其他模板数据下具有不同的行为。

Vimoi 不会擅自决定写回位置，而是显示候选标签，由你选择。

对于无法直接写回的动态内容，例如模板表达式生成的值，Vimoi 会通过 [quickfix](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-merge) 定位相关模板，供手动修改。

批量操作可以在一次合并中应用静态修改、处理歧义，并报告剩余问题。因此，即使部分修改无法自动写回，也不必放弃整个合并。

详细规则见 [:help vimoi-merge](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-merge)。

### 接入 chezmoi merge

也可以直接将 Vimoi 用作 chezmoi 的 merge tool，无需改变已有的命令行工作流。

在 `chezmoi.toml` 中添加：

```toml
[merge]
command = "nvim"
args = [
  "-c", "lua require('vimoi.api').diff_files(vim.fn.argv(0), vim.fn.argv(1))",
  "--", "{{ .Source }}", "{{ .Destination }}",
]
```

之后照常执行：

```sh
chezmoi merge ~/.bashrc
```

完成合并后，保存需要保留的文件并退出 Neovim。

确保 Vimoi 在 Neovim 启动时完成 setup。如果 chezmoi 配置文件本身也是模板，请参考 [:help vimoi-chezmoi-merge](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-chezmoi-merge) 中的转义版本。

## 编辑模板

### 语言支持

模板中的 Lua、Shell、Python 等代码仍然可以使用相应的语言工具，不必因为文件类型变成 gotmpl 而失去原有的编辑体验。

| 功能 | 支持 |
| --- | --- |
| [高亮](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-highlighting) | 同时显示模板语法和宿主语言语法 |
| [补全](#补全) | 模板数据、函数、变量、路径、块 snippet，以及宿主 LSP 候选 |
| [诊断](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-diagnostics) | 将宿主 LSP 和 nvim-lint 的诊断映射回模板 |
| [Hover](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.hover%28%29) | 按 `K` 查看宿主语言文档或模板标签的渲染结果 |
| [LSP 操作](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.lsp) | 在模板源码运行 `:VimoiLsp code_action`，Tab 补全其他宿主语言操作；完整配置见 help |

Vimoi 复用已有的 Treesitter parser、LSP 服务器和 linter 配置，无需为模板单独配置语言服务器。补全可以通过 [blink.cmp](#补全) 接入，宿主语言工具基于当前模板的渲染结果工作。

### LSP 按键

沿用现有宿主语言 LSP 配置，无须给服务器的 filetypes 增加 `gotmpl`。模板操作推荐使用调用 `vimoi.lsp` 的 buffer-local 映射。在 Vimoi 加载后、打开模板前添加：

```lua
vim.api.nvim_create_autocmd("FileType", {
  pattern = "gotmpl",
  callback = function(ev)
    local lsp = require("vimoi.lsp")
    local opts = { buffer = ev.buf }

    vim.keymap.set("n", "K", lsp.hover, opts)
    vim.keymap.set("n", "gd", lsp.definition, opts)
    vim.keymap.set("n", "gD", lsp.declaration, opts)
    vim.keymap.set("n", "grt", lsp.type_definition, opts)
    vim.keymap.set("n", "gri", lsp.implementation, opts)
    vim.keymap.set("n", "grr", lsp.references, opts)
    vim.keymap.set("n", "grn", lsp.rename, opts)
    vim.keymap.set({ "n", "x" }, "gra", lsp.code_action, opts)
    vim.keymap.set("n", "gO", lsp.document_symbol, opts)
    vim.keymap.set("i", "<C-s>", lsp.signature_help, opts)
  end,
})
```

这些映射只作用于 `gotmpl` buffer，并覆盖相同按键的全局映射。使用 `FileType` 而非 `LspAttach`，因为宿主 LSP 绑定在渲染 buffer 上。按键可按个人习惯调整；完整操作及参数见 [:help vimoi.lsp](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.lsp)。

需要按服务器能力配置时，使用 [User VimoiLspAttach / VimoiLspDetach 事件](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-lsp-events)。`event.data` 包含源码 `bufnr`、渲染 `output_buf` 和 `client_id`：用 `output_buf` 检查能力，再配置 `bufnr`。请在打开模板前注册事件处理。

自动符号高亮可在确认支持 `textDocument/documentHighlight` 后，为 `CursorHold` 注册 `lsp.document_highlight()`，移动光标时调用 `lsp.clear_references()`。模板高亮在宿主服务、渲染结果或光标映射不可用时静默跳过。

结果展示配置见 [:help vimoi-lsp-results](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-lsp-results)。

### 格式化

[:VimoiFormat](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiFormat) 默认整理模板标签的缩进和结构。

[配置宿主语言 formatter](#推荐配置)后，还可以同时格式化模板中的代码。Vimoi 将格式化产生的修改映射回模板，而不是用格式化后的渲染结果覆盖模板源码。

宿主格式化的写回支持三种模式：

| 模式 | 行为 |
| --- | --- |
| `interactive` | 应用可写回的修改，必要时交互选择落点 |
| `atomic` | 仅在全部修改均可无歧义写回时应用宿主格式化结果 |
| `partial` | 只应用无歧义的静态修改 |

推荐手动格式化时使用 `interactive`，保存时使用默认的 `atomic` 模式，避免自动格式化打断编辑。

Vimoi 不绑定特定的格式化插件。通过一个[同步 formatter 函数](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.format%28%29)，即可接入 Conform、LSP 或其他格式化工具。

配置方式见[推荐配置](#推荐配置)。

## 预览与导航

使用 [:VimoiPreview](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiPreview) 查看模板的实时输出。预览包含尚未保存的修改，并与模板窗口同步滚动，无需反复保存文件或执行 `chezmoi apply`。

在模板中，[gf](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation) 和 [gF](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation) 可以跟随共享模板、include 和路径引用。如果使用 [vim-matchup](https://github.com/andymass/vim-matchup)，还可以通过 [%](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation) 在模板控制块之间跳转。

保存[共享模板或 chezmoi 配置](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.refresh%28%29)后，相关 diff 和 preview 会自动刷新。例如，在合并过程中遇到由 `includeTemplate` 生成的动态内容，可以直接按 `gf` 跳转到共享模板，修改并保存后原 diff 会自动更新；`Ctrl-O` 可返回原模板。

需要重新加载模板数据和依赖时，使用 [:VimoiRefresh](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiRefresh)；需要中断耗时的 chezmoi 任务时，使用 [:VimoiCancel](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiCancel)。

## 推荐配置

以下示例包含常用按键和 [Conform](https://github.com/stevearc/conform.nvim) 格式化集成。可以根据自己的编辑习惯调整。

```lua
{
  "dirichy/vimoi.nvim",
  lazy = false,
  dependencies = { "stevearc/conform.nvim" },
  opts = {
    keymaps = {
      files = "<leader>cf",
      toggle = "<leader>ct",
      diff = "<leader>cd",
      preview = "<leader>cp",
      refresh = "<leader>cr",
      cancel_command = "<leader>cx",
      format = "<leader>F",
    },
    format = {
      formatter = function(bufnr)
        local err
        local ran = require("conform").format({
          bufnr = bufnr,
          async = false,
        }, function(message)
          err = message
        end)
        return not ran or err == nil
      end,
      -- format_on_save = true,
    },
    -- diagnostics = { host = false },
    -- chezmoi_source_dir = "~/dotfiles",
    -- chezmoi_config_path = "~/.config/chezmoi/chezmoi.yaml",
  },
}
```

在 setup 前设置 `vim.g.mapleader`。

模板和普通文件可以共用同一个 formatter 和格式化按键。对于模板，Vimoi 负责渲染及写回；对于普通文件，则直接调用 formatter。

如果希望在保存时自动格式化，启用 [format_on_save](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.format%28%29) 即可。手动格式化使用 `interactive` 模式，保存时使用 `atomic` 模式。

启用这些格式化入口时，请相应调整已有的格式化按键和保存 hook，避免重复执行。

### 补全

将 Vimoi source 添加到已有的 [blink.cmp](https://github.com/Saghen/blink.cmp) 配置：

```lua
require("blink.cmp").setup({
  completion = {
    accept = {
      auto_brackets = {
        blocked_filetypes = { "gotmpl" },
      },
    },
  },
  sources = {
    default = { "lsp", "path", "snippets", "buffer", "vimoi" },
    providers = {
      vimoi = { name = "Vimoi", module = "vimoi.blink" },
    },
  },
})
```

禁用 gotmpl 中的自动括号，避免为模板函数添加普通函数调用的括号。

formatter 返回 `false, err` 或抛错会取消写回并通知；只返回 `false` 可静默取消，适用于工具已自行报错的情况。Conform 示例由 Conform 自行通知，无可用 formatter 时跳过宿主格式化。

Conform、blink.cmp、LSP 和 nvim-lint 均为可选集成。完整配置及其他接入方式见 [:help vimoi-setup](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-setup)。

## 命令与按键

| 命令 | 用途 |
| --- | --- |
| [:VimoiFiles](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiFiles) | 选择受管理的文件 |
| [:VimoiToggle](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiToggle) | 切换 source / target |
| [:VimoiDiff](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiDiff) | 打开模板感知 diff |
| [:VimoiDiffGetAll](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiDiffGetAll) | 批量取回修改 |
| [:VimoiDiffPutAll](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiDiffPutAll) | 批量送出修改 |
| [:VimoiPreview](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiPreview) | 实时预览 |
| [:VimoiFormat](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiFormat) | 格式化当前 buffer |
| [:VimoiRefresh](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiRefresh) | 刷新数据与依赖 |
| [:VimoiCancel](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#%3AVimoiCancel) | 取消运行中的任务 |

Vimoi 默认不设置全局按键。以下映射仅在相应的 buffer 或窗口中生效：

| 范围 | 默认映射 |
| --- | --- |
| 模板 source | [K](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.hover%28%29) |
| 模板及 symlink source | [gf](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation)、[gF](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-navigation) |
| 模板 diff | [do](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.get_hunk%28%29)、[dp](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.put_hunk%28%29)、[dO](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.get_all%28%29)、[dP](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.put_all%28%29) 及[同步折叠键](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.fold%28%29) |

已有的 [K](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi.api.hover%28%29) 映射和自定义 `keywordprg` 会保留。可以通过 [opts.keymaps](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-setup) 修改映射，或将对应选项设为 `false` 以禁用。

完整命令、映射及 Lua API 见 [:help vimoi-commands](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-commands) 和 [:help vimoi-api](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-api)。

## 限制

| 范围 | 限制 |
| --- | --- |
| 模板写回 | 动态值、重复输出及 `define` 正文可能需要手动修改。 |
| Diff | 在单个 tab 中使用 Vimoi 的合并映射或命令，避免原生 `:diffget` / `:diffput` 及手动 `:diffoff`；详见 [diff 限制](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-limitations)。 |
| 宿主语言工具 | 仅分析当前渲染结果；宿主补全限于静态片段，跨片段编辑及 imports 等额外修改会被过滤。nvim-lint 需要支持 stdin。 |
| Treesitter | 缺少 parser 时，基础预览、diff 和写回使用实验性回退；模板格式化和块匹配需要 gotmpl parser。 |
| 文件 | 仅支持 UTF-8 文本和标准模板分隔符，暂不支持透明编辑加密 source。 |

更多细节见 [:help vimoi-limitations](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-limitations)。

遇到问题时，可以运行 [:checkhealth vimoi](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html#vimoi-troubleshooting) 检查环境。

## 更多文档

- [中文帮助](https://dirichy.github.io/vimoi.nvim/zh/vimoi.html)
- [与其他 chezmoi 插件的对比](docs/plugin-comparison.md)
- [演示与构建](docs/demos/README.md)
- [开发文档](docs/module-responsibilities.md)
- [路线图](FEATURES.md)

## 许可

[MIT](LICENSE) © 2026 dirichy
