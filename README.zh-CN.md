# vimoi.nvim

像编辑普通源代码一样编辑 chezmoi 模板。

vimoi.nvim 为 [chezmoi](https://www.chezmoi.io/) 模板提供宿主语言高亮、补全、诊断和格式化，让你继续使用熟悉的 Neovim 语言工具。它还支持模板感知的 diff，在保留模板表达式的同时，将实际文件中的修改合并回模板。

[English](README.md) · [中文帮助](doc/vimoi.cnx)

> 项目目前处于 alpha 阶段，API 和行为可能变化。目前在 Linux 上测试。

演示从一份 target 已有修改的 Lua 模板开始：先在 source 中正常编辑和格式化，再打开 diff 合并两侧修改。全程约一分钟，可以按三段观看：

1. **宿主语言编辑**：在模板中接受 Lua 补全并阅读文档；写出长行后出现 warning，一次格式化同时整理 Lua 代码与模板标签缩进。
2. **静态与 choice 合并**：用 `dp` 将刚编辑的代码送到 target，再用 `do` 取回 target 新增的内容；插入位置有歧义时，通过标签选择放在模板块内还是块后。
3. **动态冲突与手动修复**：`do` 无法直接写回 include 生成的内容，quickfix 定位到调用处；沿 `gf` 打开共享模板，将 `before` 改为 `after` 并保存，依赖追踪使剩余差异自动消失。已解决的区域折起，显示合并进度。

[高清 MP4（可暂停观看）](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4) · [录制日志](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow-logs.zip)

![编辑、格式化模板，并合并实际文件的修改](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.webp)

## 快速开始

需要 **Neovim 0.11+** 和 **chezmoi 2.x**。

使用 lazy.nvim 安装：

```lua
{ "dirichy/vimoi.nvim", lazy = false, opts = {} }
```

使用其他插件管理器时，安装后调用 `require("vimoi").setup()` 即可。使用标准 chezmoi 路径无需额外配置。

如果使用 nvim-treesitter，通过 `:TSInstall gotmpl` 安装模板 parser，以获得模板格式化、语法感知补全和块匹配支持。

安装完成后，即可使用[命令表](#命令与按键)中的命令。

语言工具集成和常用按键见[推荐配置](#推荐配置)。

## 编辑模板

### 语言支持

在模板中编辑 Lua、Shell、Python 等代码时，不必放弃原有的语言工具。Vimoi 同时提供模板和宿主语言的编辑支持：

- **高亮**：在同一个 buffer 中显示模板语法和宿主语言语法。
- **补全**：通过 blink.cmp 补全模板数据、函数、变量、路径和控制结构，也可以在静态代码中使用宿主 LSP 补全。
- **诊断**：将宿主 LSP 和 nvim-lint 的诊断映射回模板中的对应位置。
- **Hover**：按 `K` 查看宿主语言文档，或查看模板标签对应的渲染输出。

这些能力复用已有的 Treesitter parser、LSP 服务器和 linter 配置，无需为模板单独配置一套语言工具。

### 格式化

使用 `:VimoiFormat` 整理模板标签的缩进和结构。

为 `format.formatter` 传入同步函数，还可以同时格式化宿主代码。模板传入渲染后的 buffer，普通文件直接传入原 buffer；调用期间它也是当前 buffer。Vimoi 将格式化产生的静态修改写回模板，而不是用格式化后的渲染结果覆盖模板源码。

模板写回支持三种模式：

- `interactive`：应用可写回的修改，落点不唯一时交互选择；动态内容通过 quickfix 手动处理。
- `atomic`（默认）：只有全部修改均可无歧义写回时才应用格式化结果。
- `partial`：仅写回无歧义的静态修改，跳过其他部分，可能只完成部分格式化。

推荐在手动格式化时使用 `interactive`，保存时使用 `atomic`，避免自动格式化打断编辑。

配置示例见[推荐配置](#推荐配置)，完整选项见 `:help vimoi.api.format()`。

## 比较与合并修改

chezmoi 模板与实际文件通常并不相同。即使实际文件没有被修改，直接比较两者也会产生大量由模板表达式引起的差异。

`:VimoiDiff` 根据模板的**渲染结果**计算差异，但仍在 source 一侧显示可编辑的模板源码。你可以直接修改模板，并使用熟悉的 `[c`、`]c` 和折叠键浏览差异。

### 在模板与实际文件之间传递修改

Vimoi 扩展了 Neovim 的 diff 操作，使其能够处理模板与实际文件之间的修改：

| 按键 | 操作 |
| --- | --- |
| `do` | 从另一侧取回当前 hunk |
| `dp` | 将当前 hunk 送到另一侧 |
| `dO` | 取回全部剩余修改 |
| `dP` | 送出全部剩余修改 |

操作方向始终相对于当前窗口，在 source 和 target 两侧均可使用。

将修改传入 target 时，Vimoi 使用渲染后的文本；传入 source 时，则尽可能将修改写回静态文本，同时保留模板表达式和控制结构。

**这些操作只修改 buffer，不会自动保存文件或执行 `chezmoi apply`。**

### 当修改无法直接写回时

并非所有对实际文件的修改都能自动转换为对模板的修改。

例如，实际文件中新增的一行代码可能既可以放在模板控制块内部，也可以放在控制块之后；而由模板表达式生成的值，则可能需要修改表达式本身。

Vimoi 根据不同情况处理修改：

- 写回位置明确时，直接应用修改。
- 存在多个合法位置时，显示候选标签，由你选择。
- 无法自动写回时，通过 quickfix 定位相关模板内容，供手动修改。

批量操作同样支持这三种情况。你可以先合并能够处理的修改，再集中解决剩余差异，而不必在自动合并和完全手动编辑之间二选一。

详细规则见 `:help vimoi-merge`。

### 与 chezmoi merge 集成

也可以将 Vimoi 配置为 chezmoi 的 merge tool，在原有的终端工作流中使用模板感知 diff。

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

完成合并后，保存需要保留的 buffer 并退出 Neovim。

确保 Vimoi 在 Neovim 启动时完成 setup。如果 chezmoi 配置文件本身也是模板，请参考 `:help vimoi-chezmoi-merge` 中的转义版本。

## 预览与导航

使用 `:VimoiPreview` 实时查看模板的渲染结果，包括尚未保存的修改。模板与预览窗口同步滚动，无需反复保存文件或执行 `chezmoi apply`。

在模板中，可以使用 `gf` / `gF` 跟随共享模板、include 和路径引用。`gF` 也支持行号位置。

如果使用 [vim-matchup](https://github.com/andymass/vim-matchup)，还可以通过 `%` 在模板控制块之间跳转，配置见 `:help vimoi-navigation`。

保存共享模板或 chezmoi 配置后，相关预览和 diff 会自动刷新。[主演示](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4)的最后一步正是通过修改共享模板来消除剩余差异。

需要手动刷新数据和依赖时，执行 `:VimoiRefresh`；需要中断耗时的 chezmoi 任务时，执行 `:VimoiCancel`。

## 推荐配置

下面是一份适合日常使用的配置示例，包含常用按键以及可选的 [Conform](https://github.com/stevearc/conform.nvim) 格式化集成。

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
        require("conform").format({ bufnr = bufnr, async = false }, function(message)
          err = message
        end)
        return err == nil, err
      end,
      format_on_save = true,
    },
    -- diagnostics = { host = false },
    -- chezmoi_source_dir = "~/dotfiles",
    -- chezmoi_config_path = "~/.config/chezmoi/chezmoi.yaml",
  },
  config = function(_, opts)
    require("vimoi").setup(opts)
  end,
}
```

在 setup 前设置 `vim.g.mapleader`。

模板和普通文件复用同一个 formatter，也可以在函数中调用同步 LSP 格式化或其他工具。`keymaps.format` 以 `interactive` 模式格式化当前 buffer，`format.format_on_save` 在保存前使用 `atomic` 模式；两项默认关闭。未配置 formatter 时只整理模板标签。

这份配置接管原有格式化入口，请关闭已有的格式化映射和保存 hook（包括 Conform 的 `format_on_save`），避免重复执行。

### blink.cmp

将 Vimoi source 添加到已有的 [blink.cmp](https://github.com/Saghen/blink.cmp) 配置：

```lua
require("blink.cmp").setup({
  completion = {
    accept = { auto_brackets = { blocked_filetypes = { "gotmpl" } } },
  },
  sources = {
    default = { "lsp", "path", "snippets", "buffer", "vimoi" },
    providers = {
      vimoi = { name = "Vimoi", module = "vimoi.blink" },
    },
  },
})
```

禁用 gotmpl 中的自动括号，避免为模板函数补全普通函数调用的括号。宿主语言候选来自已经启用的 LSP 服务器。

格式化函数自行选择工具、client 和超时；返回 `false, err` 或抛错会取消写回。Conform、blink.cmp、LSP 和 nvim-lint 集成均为可选功能。

更多配置及其他集成方式见 `:help vimoi-setup` 和 `:help vimoi-completion`。

## 命令与按键

Lua API 均位于 `require("vimoi.api")`。

| 命令 | Lua API | 用途 |
| --- | --- | --- |
| `:VimoiFiles` | `files()` | 选择 source 文件 |
| `:VimoiToggle` | `toggle()` | 切换 source / target |
| `:VimoiDiff` | `diff()` | 打开模板感知 diff |
| `:VimoiDiffGetAll` | `get_all()` | 批量取回修改 |
| `:VimoiDiffPutAll` | `put_all()` | 批量送出修改 |
| `:VimoiPreview` | `preview()` | 实时预览 |
| `:VimoiFormat` | `format()` | 格式化当前 buffer |
| `:VimoiRefresh` | `refresh()` | 刷新数据与依赖 |
| `:VimoiCancel` | `cancel_command()` | 取消运行中的任务 |

Vimoi 默认不设置全局按键，只在相关 buffer 或窗口中提供以下局部映射：

| 范围 | 按键 |
| --- | --- |
| 模板 source | `K` |
| 模板及 symlink source | `gf` / `gF` |
| 模板 diff | `do` / `dp`、`dO` / `dP`、同步折叠键 |

已有的 `K` 映射和自定义 `keywordprg` 会保留。通过 `opts.keymaps` 可以修改或禁用单项映射，例如 `hover = false`。

完整列表见 `:help vimoi-commands` 和 `:help vimoi-setup`。

## 限制

| 范围 | 限制 |
| --- | --- |
| 模板写回 | 动态值、重复输出及 `define` 正文可能需要手动修改。 |
| Diff 操作 | 请使用 Vimoi 的映射或命令。原生 `:diffget` / `:diffput` 不具备模板感知能力；批量操作需要已有 diff。 |
| 宿主语言工具 | 基于当前渲染结果工作。补全限于静态片段，imports 等额外修改及跨片段编辑会被过滤；nvim-lint 需要支持 stdin。 |
| Treesitter | 缺少 parser 时，基础预览、diff 和写回使用实验性回退；模板格式化和块匹配需要 gotmpl parser。 |
| 文件支持 | 仅支持 UTF-8 文本和标准模板分隔符，暂不支持透明编辑 chezmoi 加密 source。 |

详细能力边界见 `:help vimoi-limitations`。遇到问题时，可以先运行 `:checkhealth vimoi`。

## 文档

- [完整帮助](doc/vimoi.cnx) · `:help vimoi-api`
- [演示与构建](docs/demos/README.md) · [演示剧本](docs/demos/storyboard.md)
- [与其他插件的对比](docs/plugin-comparison.md)
- [开发文档](docs/module-responsibilities.md)
- [路线图](FEATURES.md)

## 许可

[MIT](LICENSE) © 2026 dirichy
