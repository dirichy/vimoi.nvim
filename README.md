# vimoi.nvim

Edit chezmoi templates like ordinary source code.

vimoi.nvim provides host-language highlighting, completion, diagnostics and formatting for [chezmoi](https://www.chezmoi.io/) templates, so you can keep using familiar Neovim language tools. It also provides template-aware diff to merge changes from actual files back into templates while preserving template expressions.

[简体中文](README.zh-CN.md) · [Help](https://dirichy.github.io/vimoi.nvim/en/vimoi.html)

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

With another plugin manager, call [require("vimoi").setup()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.setup%28%29) after installation. [Standard chezmoi paths](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-setup) need no additional configuration.

If you use [nvim-treesitter](https://github.com/nvim-treesitter/nvim-treesitter), install the template parser with `:TSInstall gotmpl` for template formatting, syntax-aware completion and block matching.

After installation, use the commands in the [command table](#commands--keymaps).

For language integrations and everyday mappings, see [Recommended Configuration](#recommended-configuration).

## Edit Templates

### Language Support

Editing Lua, Shell or Python inside a template does not mean giving up your existing language tools. Vimoi supports both template syntax and the host language:

- **[Highlighting](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-highlighting):** display template and host-language syntax in the same buffer.
- **[Completion](#blinkcmp):** use blink.cmp for template data, functions, variables, paths and control structures, plus host LSP completion in static code.
- **[Diagnostics](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-diagnostics):** map host LSP and nvim-lint diagnostics back to their positions in the template.
- **[Hover](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.hover%28%29):** press `K` for host-language documentation or the rendered output of a template tag.
- **[LSP actions](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.lsp):** run `:VimoiLsp code_action` from template source. Tab completes other host-language actions; see the help for configuration.

These features reuse your existing Tree-sitter parsers, LSP servers and linter configuration. You do not need a separate language-tool configuration for templates.

### LSP Mappings

Keep your existing host-language LSP configuration; do not add `gotmpl` to the server's filetypes. For template actions, we recommend buffer-local mappings that call `vimoi.lsp`. Add this after Vimoi has loaded, before opening templates:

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

These mappings apply only to `gotmpl` buffers and override global mappings for those keys. Use `FileType` rather than `LspAttach`: the host LSP attaches to the rendered buffer. Adjust the keys to match your configuration; see [:help vimoi.lsp](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.lsp) for available actions and options.

For setup that depends on server capabilities, use the [User VimoiLspAttach / VimoiLspDetach events](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-lsp-events). Their `event.data` contains the source `bufnr`, rendered `output_buf` and `client_id`: check capabilities against `output_buf`, then configure `bufnr`. Register handlers before opening templates.

For automatic symbol highlighting, register `lsp.document_highlight()` on `CursorHold` after checking `textDocument/documentHighlight`, and `lsp.clear_references()` on cursor movement. Template highlighting silently skips unavailable host servers, rendered output or cursor mappings.

For result presentation options, see [:help vimoi-lsp-results](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-lsp-results).

### Formatting

Use [:VimoiFormat](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiFormat) to arrange template-tag indentation and structure.

Set [format.formatter](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.format%28%29) to a synchronous function to format host code too. For templates, it receives the rendered buffer; for ordinary files, it receives the original buffer. The supplied buffer is current during the call. Vimoi writes the resulting static edits back into the template instead of replacing its source with formatted rendered output.

Template write-back supports three modes:

- `interactive`: apply edits that can be written back and ask about ambiguous placements; use quickfix to resolve generated content manually.
- `atomic` (default): apply the result only when every edit can be written back unambiguously.
- `partial`: apply only unambiguous static edits and skip the rest. The document may be only partly formatted.

Use `interactive` for manual formatting and `atomic` on save to avoid interrupting editing with prompts.

See [Recommended Configuration](#recommended-configuration) for an example and [:help vimoi.api.format()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.format%28%29) for all options.

## Diff & Merge

A chezmoi template usually differs from the actual file. Even when that file has not been edited, comparing the two directly produces many differences caused by template expressions.

[:VimoiDiff](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiDiff) calculates differences against the template's **rendered output**, while showing editable template source on the source side. Edit the template directly and browse differences with familiar `[c`, `]c` and fold keys.

### Transfer Changes Between Templates and Actual Files

Vimoi extends Neovim's diff operations to transfer changes between a template and its actual file:

| Key | Action |
| --- | --- |
| [do](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.get_hunk%28%29) | Get the current hunk from the other side |
| [dp](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.put_hunk%28%29) | Put the current hunk into the other side |
| [dO](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.get_all%28%29) | Get all remaining changes |
| [dP](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.put_all%28%29) | Put all remaining changes |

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

See [:help vimoi-merge](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-merge) for detailed rules.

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

Ensure Vimoi is set up when Neovim starts. If your chezmoi configuration is itself a template, use the escaped version in [:help vimoi-chezmoi-merge](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-chezmoi-merge).

## Preview & Navigation

Use [:VimoiPreview](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiPreview) to see rendered template output as you edit, including unsaved changes. The source and preview windows scroll together, without repeatedly saving files or running `chezmoi apply`.

In templates, [gf / gF](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-navigation) follow shared templates, includes and path references. `gF` also supports line locations.

With [vim-matchup](https://github.com/andymass/vim-matchup), `%` can jump between template control blocks. See [:help vimoi-navigation](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-navigation) for configuration.

Saving a shared template or chezmoi configuration automatically refreshes related previews and diffs. Follow an include with `gf` in the current window; use `Ctrl-O` to return to the diff. The [main demo](https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.mp4) ends by editing a shared template to eliminate the remaining difference.

Use [:VimoiRefresh](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiRefresh) to refresh data and dependencies manually, or use [:VimoiCancel](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiCancel) to interrupt a slow chezmoi task.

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
        local ran = require("conform").format({ bufnr = bufnr, async = false }, function(message)
          err = message
        end)
        return not ran or err == nil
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

Templates and ordinary files share the same formatter; the function can also call synchronous LSP formatting or another tool. [keymaps.format](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.format%28%29) uses `interactive` mode, while [format.format_on_save](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.format%28%29) uses `atomic` mode before saving. Both options are disabled by default. Without a formatter, only template tags are formatted.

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

The formatter function chooses the tool, client and timeout; return `false, err` or raise an error to cancel write-back with a notification. Return `false` alone to cancel silently when the tool already reported the error. The Conform example leaves notifications to Conform and skips host formatting when no formatter is available. Conform, blink.cmp, LSP and nvim-lint integrations are all optional.

See [:help vimoi-setup](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-setup) and [:help vimoi-completion](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-completion) for more configuration and other integrations.

## Commands & Keymaps

All Lua APIs below belong to `require("vimoi.api")`.

| Command | Lua API | Use |
| --- | --- | --- |
| [:VimoiFiles](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiFiles) | [files()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.files%28%29) | Pick a source file |
| [:VimoiToggle](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiToggle) | [toggle()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.toggle%28%29) | Switch source / target |
| [:VimoiDiff](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiDiff) | [diff()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.diff%28%29) | Open a template-aware diff |
| [:VimoiDiffGetAll](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiDiffGetAll) | [get_all()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.get_all%28%29) | Get all changes |
| [:VimoiDiffPutAll](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiDiffPutAll) | [put_all()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.put_all%28%29) | Put all changes |
| [:VimoiPreview](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiPreview) | [preview()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.preview%28%29) | Live preview |
| [:VimoiFormat](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiFormat) | [format()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.format%28%29) | Format the current buffer |
| [:VimoiRefresh](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiRefresh) | [refresh()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.refresh%28%29) | Refresh data and dependencies |
| [:VimoiCancel](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#%3AVimoiCancel) | [cancel_command()](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi.api.cancel_command%28%29) | Cancel a running task |

Vimoi does not set global mappings by default. It provides these local mappings only in the relevant buffers or windows:

| Scope | Keys |
| --- | --- |
| Template source | `K` |
| Templates and symlink sources | [gf / gF](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-navigation) |
| Template diffs | `do` / `dp`, `dO` / `dP`, synchronized fold keys |

Existing `K` mappings and custom `keywordprg` are preserved. Change or disable an individual mapping through [opts.keymaps](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-setup), for example `hover = false`.

See [:help vimoi-commands](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-commands) and [:help vimoi-setup](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-setup) for complete lists.

## Limitations

| Area | Limitation |
| --- | --- |
| Template write-back | Dynamic values, repeated output and `define` bodies may need manual edits. |
| Diff operations | Use one tab and Vimoi’s merge mappings or commands. Avoid native `:diffget` / `:diffput` and manual `:diffoff`; see [diff limitations](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-limitations). |
| Host-language tools | Work from current rendered output. Completion is limited to static fragments; imports and cross-fragment edits are filtered. nvim-lint requires stdin support. |
| Tree-sitter | Without a parser, basic preview, diff and write-back use an experimental fallback. Template formatting and block matching require gotmpl. |
| File support | UTF-8 text and standard template delimiters only. No transparent editing of chezmoi-encrypted source. |

See [:help vimoi-limitations](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-limitations) for detailed boundaries. If something is wrong, start with [:checkhealth vimoi](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-troubleshooting).

## Documentation

- [Full help](https://dirichy.github.io/vimoi.nvim/en/vimoi.html) · [:help vimoi-api](https://dirichy.github.io/vimoi.nvim/en/vimoi.html#vimoi-api)
- [Demo and build](docs/demos/README.md) · [Storyboard](docs/demos/storyboard.md)
- [Plugin comparison](docs/plugin-comparison.md)
- [Development notes](docs/module-responsibilities.md)
- [Roadmap](FEATURES.md)

## License

[MIT](LICENSE) © 2026 dirichy
