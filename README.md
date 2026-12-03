# vimoi.nvim

Edit chezmoi templates like ordinary source code.

vimoi.nvim provides host-language highlighting, completion, diagnostics and formatting for [chezmoi](https://www.chezmoi.io/) templates, so you can keep using familiar Neovim language tools. It also provides template-aware diff to merge changes from actual files back into templates while preserving template expressions.

[简体中文](README.zh-CN.md) · [Help](doc/vimoi.txt)

> This project is in alpha. APIs and behavior may change. Tested on Linux.

A one-minute workflow: complete, diagnose and format Lua inside a template, then merge static edits and choose insertion positions with `dp` / `do`. Follow quickfix and `gf` to resolve a dynamic conflict in a shared template. Saving refreshes the diff, with resolved regions folded away.

[HD MP4 (pause as needed)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4) · [Recording logs](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow-logs.zip)

![Edit and format templates, then merge changes from actual files](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.webp)

## Quick Start

Requires **Neovim 0.11+** and **chezmoi 2.x**.

Install with [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "dirichy/vimoi.nvim", lazy = false, opts = {} }
```

With another plugin manager, call [require("vimoi").setup()](doc/vimoi.txt#L1004) after installation. [Standard chezmoi paths](doc/vimoi.txt#L720) need no additional configuration.

If you use [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), install the template parser with `:TSInstall gotmpl` for template formatting, syntax-aware completion and block matching.

After installation, use the commands in the [command table](#commands--keymaps).

For language integrations and everyday mappings, see [Recommended Configuration](#recommended-configuration).

## Edit Templates

### Language Support

Editing Lua, Shell or Python inside a template does not mean giving up your existing language tools. Vimoi supports both template syntax and the host language:

- **[Highlighting](doc/vimoi.txt#L354):** display template and host-language syntax in the same buffer.
- **[Completion](#blinkcmp):** use blink.cmp for template data, functions, variables, paths and control structures, plus host LSP completion in static code.
- **[Diagnostics](doc/vimoi.txt#L433):** map host LSP and nvim-lint diagnostics back to their positions in the template.
- **[Hover](doc/vimoi.txt#L1086):** press `K` for host-language documentation or the rendered output of a template tag.

These features reuse your existing Tree-sitter parsers, LSP servers and linter configuration. You do not need a separate language-tool configuration for templates.

### Formatting

Use [:VimoiFormat](doc/vimoi.txt#L932) to arrange template-tag indentation and structure.

Set [format.formatter](doc/vimoi.txt#L1127) to a synchronous function to format host code too. For templates, it receives the rendered buffer; for ordinary files, it receives the original buffer. The supplied buffer is current during the call. Vimoi writes the resulting static edits back into the template instead of replacing its source with formatted rendered output.

Template write-back supports three modes:

- `interactive`: apply edits that can be written back and ask about ambiguous placements; use quickfix to resolve generated content manually.
- `atomic` (default): apply the result only when every edit can be written back unambiguously.
- `partial`: apply only unambiguous static edits and skip the rest. The document may be only partly formatted.

Use `interactive` for manual formatting and `atomic` on save to avoid interrupting editing with prompts.

See [Recommended Configuration](#recommended-configuration) for an example and [:help vimoi.api.format()](doc/vimoi.txt#L1127) for all options.

## Diff & Merge

A chezmoi template usually differs from the actual file. Even when that file has not been edited, comparing the two directly produces many differences caused by template expressions.

[:VimoiDiff](doc/vimoi.txt#L893) calculates differences against the template's **rendered output**, while showing editable template source on the source side. Edit the template directly and browse differences with familiar `[c`, `]c` and fold keys.

### Transfer Changes Between Templates and Actual Files

Vimoi extends Neovim's diff operations to transfer changes between a template and its actual file:

| Key | Action |
| --- | --- |
| [do](doc/vimoi.txt#L1077) | Get the current hunk from the other side |
| [dp](doc/vimoi.txt#L1070) | Put the current hunk into the other side |
| [dO](doc/vimoi.txt#L1226) | Get all remaining changes |
| [dP](doc/vimoi.txt#L1224) | Put all remaining changes |

Direction is always relative to the current window. These operations work from both source and target.

Transfers into target use rendered text. Transfers into source write back static text where possible, preserving template expressions and control structures.

**These operations only change buffers. They do not save files or run `chezmoi apply`.**

### When Changes Cannot Be Written Back Directly

Not every edit to an actual file can be translated automatically into a template edit.

For example, an inserted line may belong inside a template control block or after it. A value generated by a template expression may require editing the expression itself.

Vimoi handles these cases differently:

- Apply edits directly when their source position is clear.
- Show candidate labels when several positions are valid, so you can choose.
- Locate template content in quickfix for manual editing when automatic write-back is unavailable.

Batch operations support all three cases. Merge the changes that can be handled first, then resolve the remaining differences without choosing between fully automatic merging and doing everything by hand.

See [:help vimoi-merge](doc/vimoi.txt#L191) for detailed rules.

### Integrate with chezmoi merge

You can configure Vimoi as chezmoi's merge tool to use template-aware diff from your existing terminal workflow.

Add this to `chezmoi.toml`:

```toml
[merge]
command = "nvim"
args = [
  "-c", "lua require('vimoi.api').diff_files(vim.fn.argv(0), vim.fn.argv(1))",
  "--", "{{ .Source }}", "{{ .Destination }}",
]
```

Then run the usual command:

```sh
chezmoi merge ~/.bashrc
```

After merging, save the buffers you want to keep and quit Neovim.

Ensure Vimoi is set up when Neovim starts. If your chezmoi configuration is itself a template, use the escaped version in [:help vimoi-chezmoi-merge](doc/vimoi.txt#L283).

## Preview & Navigation

Use [:VimoiPreview](doc/vimoi.txt#L887) to see rendered template output as you edit, including unsaved changes. The source and preview windows scroll together, without repeatedly saving files or running `chezmoi apply`.

In templates, [gf / gF](doc/vimoi.txt#L104) follow shared templates, includes and path references. `gF` also supports line locations.

With [vim-matchup](https://github.com/andymass/vim-matchup), `%` can jump between template control blocks. See [:help vimoi-navigation](doc/vimoi.txt#L104) for configuration.

Saving a shared template or chezmoi configuration automatically refreshes related previews and diffs. To keep a diff open while editing an include, open an extra split before following its path. The [main demo](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4) ends by editing a shared template to eliminate the remaining difference.

Use [:VimoiRefresh](doc/vimoi.txt#L917) to refresh data and dependencies manually, or use [:VimoiCancel](doc/vimoi.txt#L924) to interrupt a slow chezmoi task.

## Recommended Configuration

This example provides everyday mappings and optional [Conform](https://github.com/stevearc/conform.nvim) formatting integration.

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

Set `vim.g.mapleader` before setup.

Templates and ordinary files share the same formatter; the function can also call synchronous LSP formatting or another tool. [keymaps.format](doc/vimoi.txt#L1127) uses `interactive` mode, while [format.format_on_save](doc/vimoi.txt#L1127) uses `atomic` mode before saving. Both options are disabled by default. Without a formatter, only template tags are formatted.

This configuration takes over your formatting entry points. Disable existing formatting mappings and save hooks, including Conform’s `format_on_save`, to avoid duplicate execution.

### blink.cmp

Add the Vimoi source to your existing [blink.cmp](https://github.com/Saghen/blink.cmp) configuration:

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

Disable automatic brackets in gotmpl to avoid adding ordinary function-call parentheses to template functions. Host-language candidates come from enabled LSP servers.

The formatter function chooses the tool, client and timeout; return `false, err` or raise an error to cancel write-back. Conform, blink.cmp, LSP and nvim-lint integrations are all optional.

See [:help vimoi-setup](doc/vimoi.txt#L720) and [:help vimoi-completion](doc/vimoi.txt#L480) for more configuration and other integrations.

## Commands & Keymaps

All Lua APIs below belong to `require("vimoi.api")`.

| Command | Lua API | Use |
| --- | --- | --- |
| [:VimoiFiles](doc/vimoi.txt#L863) | [files()](doc/vimoi.txt#L1020) | Pick a source file |
| [:VimoiToggle](doc/vimoi.txt#L878) | [toggle()](doc/vimoi.txt#L1026) | Switch source / target |
| [:VimoiDiff](doc/vimoi.txt#L893) | [diff()](doc/vimoi.txt#L1033) | Open a template-aware diff |
| [:VimoiDiffGetAll](doc/vimoi.txt#L941) | [get_all()](doc/vimoi.txt#L1226) | Get all changes |
| [:VimoiDiffPutAll](doc/vimoi.txt#L937) | [put_all()](doc/vimoi.txt#L1224) | Put all changes |
| [:VimoiPreview](doc/vimoi.txt#L887) | [preview()](doc/vimoi.txt#L1063) | Live preview |
| [:VimoiFormat](doc/vimoi.txt#L932) | [format()](doc/vimoi.txt#L1127) | Format the current buffer |
| [:VimoiRefresh](doc/vimoi.txt#L917) | [refresh()](doc/vimoi.txt#L1008) | Refresh data and dependencies |
| [:VimoiCancel](doc/vimoi.txt#L924) | [cancel_command()](doc/vimoi.txt#L1264) | Cancel a running task |

Vimoi does not set global mappings by default. It provides these local mappings only in the relevant buffers or windows:

| Scope | Keys |
| --- | --- |
| Template source | `K` |
| Templates and symlink sources | [gf / gF](doc/vimoi.txt#L104) |
| Template diffs | `do` / `dp`, `dO` / `dP`, synchronized fold keys |

Existing `K` mappings and custom `keywordprg` are preserved. Change or disable an individual mapping through [opts.keymaps](doc/vimoi.txt#L720), for example `hover = false`.

See [:help vimoi-commands](doc/vimoi.txt#L861) and [:help vimoi-setup](doc/vimoi.txt#L720) for complete lists.

## Limitations

| Area | Limitation |
| --- | --- |
| Template write-back | Dynamic values, repeated output and `define` bodies may need manual edits. |
| Diff operations | Use Vimoi's mappings or commands. Native `:diffget` / `:diffput` are not template-aware; batch operations require an existing diff. |
| Host-language tools | Work from current rendered output. Completion is limited to static fragments; imports and cross-fragment edits are filtered. nvim-lint requires stdin support. |
| Tree-sitter | Without a parser, basic preview, diff and write-back use an experimental fallback. Template formatting and block matching require gotmpl. |
| File support | UTF-8 text and standard template delimiters only. No transparent editing of chezmoi-encrypted source. |

See [:help vimoi-limitations](doc/vimoi.txt#L1270) for detailed boundaries. If something is wrong, start with [:checkhealth vimoi](doc/vimoi.txt#L1339).

## Documentation

- [Full help](doc/vimoi.txt) · [:help vimoi-api](doc/vimoi.txt#L996)
- [Demo and build](docs/demos/README.md) · [Storyboard](docs/demos/storyboard.md)
- [Plugin comparison](docs/plugin-comparison.md)
- [Development notes](docs/module-responsibilities.md)
- [Roadmap](FEATURES.md)

## License

[MIT](LICENSE) © 2026 dirichy
