# vimoi.nvim

Edit [chezmoi](https://www.chezmoi.io/) templates in Neovim, preview their output, and bring static target changes back into source while preserving expressions.

[简体中文](README.zh-CN.md) · [Help](doc/vimoi.txt)

> This project is in alpha. APIs and behavior may change.

## Demos

**Template-aware diff.** Compare rendered output with the actual file, transfer hunks in both directions, and choose insertion positions. [MP4](https://github.com/dirichy/vimoi.nvim/releases/download/demos/diff.mp4)

![Template diff: synchronized scrolling, hunk transfer, and insertion choices](https://github.com/dirichy/vimoi.nvim/releases/download/demos/diff.gif)

**Static write-back.** Bring target changes into the template in bulk while preserving expressions. [MP4](https://github.com/dirichy/vimoi.nvim/releases/download/demos/readd.mp4)

![Write static changes back to source while preserving template expressions](https://github.com/dirichy/vimoi.nvim/releases/download/demos/readd.gif)

**Live preview.** Edit unsaved templates with synchronized scrolling, branch changes, undo, and error recovery. [MP4](https://github.com/dirichy/vimoi.nvim/releases/download/demos/preview.mp4)

![Live template preview: static edits, branch changes, and undo](https://github.com/dirichy/vimoi.nvim/releases/download/demos/preview.gif)

## Installation and configuration

Requires Neovim 0.11+ and chezmoi 2.x. The `gotmpl` Tree-sitter parser is recommended for full template highlighting,
precise syntax-aware completion, template-reference navigation, and template block matching. Without it, an experimental
fallback still supports preview, diff, static write-back, and basic completion: action detection uses line-local regular
expressions and variable completion may include names from unrelated scopes. Chezmoi still validates template expressions.
Host-language parsers are optional; rendered highlighting uses Vim syntax when no host parser is available. blink.cmp is
optional unless you want Vimoi's completion source. Tested on Linux.

With lazy.nvim:

```lua
{
  "dirichy/vimoi.nvim",
  lazy = false,
  opts = {},
}
```

With another plugin manager, install the plugin and call `require("vimoi").setup()`.
Run `:checkhealth vimoi` after installation.

The defaults work without extra options. For example, customize lazy.nvim's `opts`:

```lua
opts = {
  chezmoi_source_dir = "~/dotfiles", -- Only if you use a custom source directory
  split = "horizontal", -- Stacked windows
  keymaps = { goto_file = false }, -- Disable template gf navigation
}
```

On a blank startup, `setup()` keeps only configuration, file detection and command entries.
Highlighting and rendering load when a template or an explicit operation needs them.
File detection uses Neovim's native `ftdetect`; filename checks do not initialize highlighting.
Setup does not run chezmoi or scan the source tree for watches.
Watching starts on the first chezmoi command or shared-template lookup; manual cache invalidation
still rescans watches. Source/target mappings are queried on the first
cache miss, including when opening a source file, and reused until invalidated.
The source directory defaults to `$XDG_DATA_HOME/chezmoi`, or `~/.local/share/chezmoi`.
The config file defaults to `$XDG_CONFIG_HOME/chezmoi/chezmoi.toml`, or
`~/.config/chezmoi/chezmoi.toml`. Unset or empty XDG variables use the home fallback.
Set `chezmoi_source_dir` and `chezmoi_config_path` explicitly for custom locations
or a YAML/JSON config. The plugin passes `--source` and `--config` on every call;
it does not query or infer these paths from chezmoi or wrappers. With `.chezmoiroot`,
use the actual source-state directory reported by `chezmoi source-path`.

See `:help vimoi-setup` for all options. Configure the plugin once at startup;
restart Neovim after changing options.
See [Plugin integrations](#plugin-integrations) for optional plugin setup.

## Usage

Open a chezmoi-managed source or target, then use these commands:

| Command | Purpose |
| --- | --- |
| `:VimoiFiles` | Pick a managed file and open its source |
| `:VimoiToggle` | Switch source / target, preserving unsaved edits |
| `:VimoiPreview` | Preview the current template as you type, without saving |
| `:VimoiDiff` | Compare rendered output with the actual target |
| `:VimoiDiffPutAll` / `:VimoiDiffGetAll` | Transfer all hunks in the current diff |
| `:VimoiCancel` | Cancel slow tasks |

Global entry mappings are disabled by default. To use shortcuts, set
`vim.g.mapleader` before setup and choose mappings in `opts.keymaps`, for example:

```lua
opts = {
  keymaps = {
    diff = "<leader>cd",
    preview = "<leader>cp",
    toggle = "<leader>ct",
    files = "<leader>cf",
    invalidate_cache = "<leader>cr",
    cancel_command = "<leader>cx",
  },
}
```

`gf` / `gF` remain automatic in templates and symlink sources; `do` / `dp` and
fold keys remain automatic in diff views. Set `keymaps = false` to disable all
mappings; see `:help vimoi-setup` for individual options.

`:VimoiFiles` lists managed files and symlinks through `vim.ui.select`, reusing
your configured picker UI. Search by target paths such as `.config/nvim/init.lua`;
select an entry to edit its source. Use `:VimoiToggle` to switch to its target.
To search by source names instead, set `files = { path = "source" }` in `setup()`
(default: `"target"`). The list is refreshed each time and respects chezmoi's ignore
rules. Cancel a slow query with `:VimoiCancel`.

Path arguments are also available; see `:help vimoi-commands`.
Preview supports unnamed buffers and template fragments. Failed renders retain the previous
output and mark it stale. Close either window to end a diff/preview.

### Compare and write back

Use `[c` / `]c` to navigate changes and `zo` / `zc` to show or hide context.
In a template diff:

| Current window | `do`: get into this window | `dp`: put into the other window |
| --- | --- | --- |
| Source template | Write target changes back to the template | Put rendered output into the target |
| Target | Get rendered template output | Write target changes back to the template |

Use the plugin's `do` / `dp` mappings or `:VimoiDiffGet` / `:VimoiDiffPut`;
native `:diffget` / `:diffput` copy template source text. Plain files retain native `do` / `dp` behavior.

`:VimoiDiffPutAll` / `:VimoiDiffGetAll` follow the current window's `dp` / `do` direction.
Template diffs default to `dP` / `dO`; customize or disable them with
`keymaps.diff_put_all` / `diff_get_all`.
GetAll in source or PutAll in target writes identifiable static changes back to source
while preserving expressions. They require an open diff, accept no paths, and do not promote previews.
All-hunk transfer, `do` / `dp`, and host formatting share the same merge engine and modes:

| `mode` | Behavior |
| --- | --- |
| `"atomic"` | Any rejected edit or unresolved choice cancels the whole operation; notify once with a count/reason, no picker or quickfix. |
| `"interactive"` | Ask about choices, apply accepted edits, then open and focus quickfix for unresolved changes. |
| `"partial"` | Apply only unambiguous edits; report skipped edits by notification, without a picker or quickfix. |

All-hunk and single-hunk operations default to `"interactive"`; host formatting defaults to
`"atomic"`. A single hunk may contain multiple edits and partially succeed.
Before each choice, Vimoi locates the target hunk and opens its folds.
A centered floating panel reuses the source buffer, with a fixed
header showing the pending text and instructions. Bright inline labels
(`a`, `s`, `d`, …) mark the source placements;
press a label to choose, or `Esc` / `Ctrl-C` to skip. The highlighted header shows
up to four lines (80 characters per line), with `...` for omitted content.
Selection uses native `getchar`; Vimoi closes the panel and checks the buffers
and rendering context again before writing.
Quickfix shows source positions and reasons; Enter jumps, and
`:cnext` / `:cprev` navigate. Positions account for edits applied in the same
operation. Successful interactive retries clear only their own current issue list.

```lua
require("vimoi").setup({
  format = { mode = "atomic" },
})
local api = require("vimoi.api")
api.get_all({ mode = "partial" }) -- from the source window of an open diff
api.put_hunk({ mode = "atomic" })
api.get_hunk({ mode = "partial" })
api.format({ mode = "interactive" })
```

Plain-file PutAll/GetAll use native `:%diffput` / `:%diffget`, copying the peer's
current text, including unsaved edits. Two diff buffers are required. Use `u` to undo.

**Write-back changes buffers without saving or applying.** Review and save with `:write`,
then run `chezmoi apply` to deploy.

![Plain source filetype detection, native diff, and write-back of unsaved target text](https://github.com/dirichy/vimoi.nvim/releases/download/demos/plain.gif)

[Plain file recording (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/plain.mp4)

## Highlighting and diagnostics

Template and host-language highlighting are enabled by default; inactive branches use comment colors.
Rendered mode reads Tree-sitter or Vim syntax colors from complete output and maps them onto the template.
Nonempty `block` bodies map like ordinary text for highlighting, scrolling, diff and merge.
Set `highlight.mode = "injection"` to highlight host fragments directly, or `"disabled"`
to keep only template highlighting. Customize action backgrounds with `highlight.template_bg`.
In injection mode, missing host parsers use Vim syntax directly on the template as a best-effort fallback.

![Rendered host colors, inactive branches, and template action backgrounds](https://github.com/dirichy/vimoi.nvim/releases/download/demos/highlighting.gif)

[Full-resolution highlighting demo (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/highlighting.mp4)

[Injection highlighting (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/injection.mp4) · [Host highlighting disabled (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/disabled.mp4)

Template errors are checked as you edit. Host diagnostics reuse your enabled Neovim LSP
or nvim-lint configuration, checking rendered output and mapping errors back to source.
nvim-lint supports stdin linters only. Set `diagnostics.host = false` for template diagnostics only.
Set `render.debounce` to change the default 500ms wait for structural or rendering-context changes;
literal-only edits reuse the cached skeleton immediately.
See `:help vimoi-highlighting` and `:help vimoi-diagnostics`.

![Template and LuaLS diagnostics, host hover documentation and blink function completion](https://github.com/dirichy/vimoi.nvim/releases/download/demos/diagnostics.gif)

[Full-resolution host LSP demo (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/diagnostics.mp4)

## Completion

For setup, see [Plugin integrations → blink.cmp](#blinkcmp).

Completes functions, data fields, local variables, paths, and block snippets. With no `gotmpl` parser, completion falls
back to line-local action detection and buffer-wide variable-name matching, so the menu may contain extra candidates.

Control value masking in vimoi's setup options:

```lua
require("vimoi").setup({
  completion = {
    mask = function(key)
      return key:lower():match("password") ~= nil or key:lower():match("token") ~= nil
    end,
  },
})
```

`completion.mask` defaults to `"hint"`: all values are masked, with a short
`See :help vimoi-completion-mask` hint. Set `true` to mask without the hint, or
`false` to show all values. A function receives the full field path without a
leading dot (for example `account.token`); returning `true` masks that value
without the hint. Masked values use `[ masked]`, including in object previews.
Masking a parent also masks all its descendants. Lists use one-based paths such
as `accounts.1.token`. Previews are bounded and truncated; field-name masking
only covers paths matched by your function.
The cached data view replaces runtime-only fields before exposing it to consumers. Completion makes a private copy
and fills fields that can be determined from the current managed buffer. Value documentation comes from
that sanitized view; runtime fields such as
`.chezmoi.command`, `.chezmoi.args`, `.chezmoi.sourceFile`, and `.chezmoi.targetFile`
are shown as `[runtime value]` because they can differ during template execution.

![Real completion menus for data, functions, variables, paths, and block snippets](https://github.com/dirichy/vimoi.nvim/releases/download/demos/completion.gif)

[Full-resolution completion demo (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/completion.mp4)

## Path navigation

In templates and symlink sources, `gf` follows includes, shared templates, globs, and symlink paths;
`gF` also supports `path:line[:column]`. Multiple matches open a picker; targets with local source files open their source preferentially.
Source/target navigation resolves filenames without downloading externals or evaluating ignore rules.
After changing configuration or attributes, call `require("vimoi.api").invalidate_cache()` if an existing mapping is stale.
Enable `%` matching for template blocks through the [vim-matchup integration](#vim-matchup).
See `:help vimoi-navigation` for path rules.

![Source/target switching preserves unsaved edits; gf/gF navigation and vim-matchup block matching](https://github.com/dirichy/vimoi.nvim/releases/download/demos/navigation.gif)

[Navigation and switching recording (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/navigation.mp4)

## Cancel tasks and refresh

Background tasks show progress after 1000ms. Literal edits rebuild from the cached
skeleton immediately; structural or rendering-context changes use a 500ms debounce.
Cancel running tasks with `:VimoiCancel`, even before progress appears.
In a focused waiting float, use `q`, `Esc`, or `Ctrl-C`. Canceled pending write-back does not continue.

![Cancel a real slow render, continue editing, and open a working preview](https://github.com/dirichy/vimoi.nvim/releases/download/demos/cancel.gif)

[Task cancellation recording (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/cancel.mp4)

Data, configuration, and discovered shared-template changes refresh automatically.
Call `require("vimoi.api").invalidate_cache()` if results remain stale. Template execution may invoke password helpers;
waits can be canceled and have no default timeout.

![Existing previews refresh after shared template and configuration data changes](https://github.com/dirichy/vimoi.nvim/releases/download/demos/dependencies.gif)

[Full-resolution dependency refresh demo (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/dependencies.mp4)

## Hover documentation and tag preview

Call `require("vimoi.api").hover()` on static template text to show documentation
from the host LSP attached to rendered output. Enable the host server as usual;
current rendered output is required. Float options such as `border` and `silent`
follow Neovim hover. K defaults to template source, preserving user mappings and custom
`keywordprg`; set `keymaps.hover = false` to disable it. For a custom K across filetypes:

```lua
vim.keymap.set("n", "K", function()
  if vim.bo.filetype == "gotmpl" then
    require("vimoi.api").hover()
  else
    vim.lsp.buf.hover()
  end
end, { desc = "Hover Documentation" })
```

Inside a template tag, the same call previews its rendered output with host syntax
highlighting, without an LSP request or re-executing the expression. Previews
use a rounded border and a "Rendered preview" title by default; pass border/title
options to customize the float. Adjacent tags have separate previews; repeated tags use their first execution. Empty/control tags
and unexecuted branches open no float. Static text uses host LSP hover through its
first execution. Responses are discarded if the cursor, source,
output or rendering context changes. Hover shows documentation without modifying
buffers or projecting the server's output-range highlighting onto source.

## Host formatting

Configure the formatting steps once, then use `:VimoiFormat` or `api.format()`:

```lua
require("vimoi").setup({
  format = { gotmpl = true, host = { provider = "conform" } },
})

local api = require("vimoi.api")
api.format()                       -- configured host + template formatting
api.format({ host = false })       -- template tags only for this call
api.format({ gotmpl = false })     -- configured host only for this call
api.format({ host = { provider = "lsp", name = "lua_ls" } })
```

Defaults are `format = { gotmpl = true, host = false, mode = "atomic" }`. Per-call options merge
into setup defaults, including nested host fields, without changing configuration.
Pass `buf` to select a source buffer. Only LSP and Conform providers are supported.
Conform uses the rendered buffer's host filetype and existing configuration; LSP
uses one attached formatting client (`name` selects one when several match).
Optional `host.timeout_ms` overrides the provider's normal timeout.

Host formatting uses the same three merge modes described above. The default
atomic mode requires the complete result to map back to static text; otherwise
it cancels. Interactive/partial modes retain only accepted source edits, so the
result may be partly formatted. After success or failure, rendered output refreshes
asynchronously from current source; host features wait for the new mapping.
Interactive mode lists unresolved edits in quickfix. Override setup per call with
`format({ mode = "interactive" })`. Source or rendering-context changes during a
wait also cancel it. Files are not saved.
Host runs before gotmpl; host failure stops the remaining step. If template
indentation fails, successful host edits remain. A successful combination shares
one undo step.

Define one callback for your formatting keymap and autocmd. Route by filetype
so plugin load order does not replace the callback:

```lua
local function format(args)
  local buf = args and args.buf or vim.api.nvim_get_current_buf()
  if vim.bo[buf].filetype == "gotmpl" then
    require("vimoi.api").format({
      buf = buf,
      mode = args and "atomic" or "interactive",
    })
  else
    require("conform").format({ bufnr = buf, async = false })
  end
end

vim.keymap.set("n", "<leader>f", format, { desc = "Format Code" })
vim.api.nvim_create_autocmd("BufWritePre", { callback = format })
```

Gotmpl buffers use vimoi's formatting configuration, with interactive mode for the
keymap and atomic mode on save so saving never opens a choice prompt. Other buffers
use Conform.
Use this same callback in your plugin manager's keymap specification.
Replace the previous formatting hooks, including Conform's own format-on-save
when using this autocmd. The callback returns nothing so successful formatting
does not unregister the autocmd.

![Format gotmpl and host Lua together with live preview, undo and redo](https://github.com/dirichy/vimoi.nvim/releases/download/demos/format.gif)

[Combined formatting demo (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/format.mp4)

## Template formatting

With the default formatting options, run `:VimoiFormat` or call
`require("vimoi.api").format()` to indent single-line
actions at the start of a line according to template block nesting. This includes
assignments, variable output, function and `template` calls, and control actions.
Trailing text is allowed; only the first action on each line is formatted:

```gotmpl
{{- if .enabled }}
  {{- $items := .items }}
  {{- range $items }}
{{     .name }}: enabled
  {{- end }}
{{- end }}
```

Requires the `gotmpl` Tree-sitter parser. Actions with left trim (`{{- … }}`) use
external indentation and one space before the expression inside the action. Other
actions preserve existing external whitespace and add only the missing indentation
inside the action. Total indentation is the external display width plus extra
internal spaces; the required single separator before the expression is not counted.
If external indentation already exceeds the target, only that separator remains
inside. Tab display widths follow the buffer's `tabstop` / `vartabstop`. Right
trim alone (`{{ … -}}`) does not permit external indentation. Uses spaces and the
buffer's `shiftwidth` (`tabstop` when zero). Newlines, output text, trim markers,
expression tokens, and comment contents stay untouched. Actions after host text,
later actions on the same line, and multiline actions are skipped. Comments keep
their internal spacing; only single-line comments with left trim can have their
external indentation changed. Tree-sitter syntax errors prevent edits. The command
does not execute templates, format the host language, or save files. Undo restores
the whole change. No default mapping is installed; `=` and `gq` retain their usual behavior.

For Conform setup, see [Plugin integrations → conform.nvim](#conformnvim).

## Plugin integrations

These plugins are optional. Install the ones you need and merge the examples into
each plugin's existing configuration.

### blink.cmp

The same `vimoi` source also provides host LSP completion in static template text.
Enable the host server as usual; an existing rendered result is required. Repeated
fragments use their first execution, and acceptance edits their shared source.
Disable host candidates separately with `setup({ completion = { host = false } })`.

Host edits must stay within the source cursor's static fragment. Literal `{{` is
escaped automatically. Cross-fragment edits, additional edits (such as imports),
and commands are filtered; resolve-time additions also cancel acceptance. Multi-line
text and ordinary placeholder snippets are supported. Snippet parsing and template
escaping run only when accepting an item. Snippets requiring template escaping,
variables, or choices are currently rejected on acceptance. Further typing or
cursor movement invalidates old candidates and triggers fresh requests. Only blink
is supported; native omnifunc is not configured.

Register Vimoi's completion source in [blink.cmp](https://github.com/Saghen/blink.cmp):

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
      vimoi = {
        name = "Vimoi",
        module = "vimoi.blink",
        score_offset = 100,
      },
    },
  },
})
```

`blocked_filetypes` prevents automatic parentheses on template function completions.
See [Completion](#completion) for features and value masking options.

### vim-matchup

Install [vim-matchup](https://github.com/andymass/vim-matchup) and enable Tree-sitter
matching before loading it:

```lua
vim.g.matchup_treesitter_enabled = true
```

Requires the `gotmpl` Tree-sitter parser. Vimoi supplies template block matching
queries so `%` can navigate `if` / `else` / `end`, `range`, `with`, `define`, and `block`.

### conform.nvim

Use Conform as the host provider through `setup({ format = { host = { provider =
"conform" } } })`, and call `vimoi.api.format()` for templates. See
[Host formatting](#host-formatting) for a shared keymap and save hook.
Remove the old `formatters.vimoi` and `formatters_by_ft.gotmpl = { "vimoi" }`
entries; the template-only Conform adapter has been removed.

## Lua API

`require("vimoi.api").diff_buffers(source_buf, target_buf, { filetype = "yaml" })`
compares two loaded buffers, including unnamed and scratch buffers, with the same hunk operations and GetAll.
See `:help vimoi-api` for the full API.

![Horizontal diff of unnamed scratch buffers, hunk write-back, undo, and GetAll](https://github.com/dirichy/vimoi.nvim/releases/download/demos/buffers.gif)

[Buffer API and horizontal splits recording (MP4)](https://github.com/dirichy/vimoi.nvim/releases/download/demos/buffers.mp4)

## Compared with chezmoi-template.nvim

Both support direct source editing, live preview, template and host highlighting, blink completion,
and template navigation. Their focus differs. This comparison uses
[chezmoi-template.nvim source](https://github.com/dpezto/chezmoi-template.nvim/tree/670ba83095ba6571f3125a5e5fd4118505a2c3c6), checked on 2026-10-25.

| Feature | vimoi.nvim | chezmoi-template.nvim |
| --- | --- | --- |
| Compare and write back | Template-aware native diff, bidirectional hunks, all-hunk PutAll/GetAll | Preview annotations against the deployed file |
| Host highlighting | Rendered output projection by default, optional injection | Tree-sitter injection |
| Diagnostics | Template checks as you edit, plus LSP / nvim-lint host checks | Template execution checks on save |
| Completion | Functions, data fields, locals, paths, block snippets; optional filtered data value docs | Functions, data fields with value docs, sensitive-field masking, block snippets |
| Template formatting | Indent line-leading actions, preserving output text | Conform host formatting and directive indentation |
| Target icons, transparent encryption | Not provided | mini.icons, optional decrypt/encrypt |
| File selection and deployment | Managed-file picker and source / target toggle; deploy with the CLI | Multiple file pickers, apply commands, apply on save by default |
| Default mappings | Buffer navigation and diff operations; global shortcuts opt-in | Opt-in source-buffer mappings |
| Neovim requirement | 0.11+ | 0.10+ |

Consider it for formatting, encryption, and deployment integrations. vimoi focuses on comparing rendered
output and bringing static changes from actual files back into templates.
See the [implementation comparison and historical research](docs/plugin-comparison.md) (Chinese).

## Scope and limitations

- Changes to dynamic or repeated output and `define` bodies usually need manual source edits.
- Custom template delimiters and templates producing different results under `chezmoi cat` and `apply` are unsupported.
- Source templates and rendered output must be valid UTF-8 text.
- Icons, file browsing, and apply commands are not provided; deploy with the chezmoi CLI.
- Transparent editing of chezmoi-encrypted source is not provided. For repository encryption, we recommend [git-crypt](https://github.com/AGWA/git-crypt): unlocked templates are directly editable, and the local working tree is plaintext. See [chezmoi transparent encryption](https://www.chezmoi.io/user-guide/encryption/transparent/).

See `:help vimoi-limitations` for further constraints.

## Help

Run `:checkhealth vimoi` to check your setup, or `:help vimoi.nvim` for the full manual.
[Recording demos](docs/demos/README.md) · [Development notes](docs/module-responsibilities.md) · [Roadmap](FEATURES.md)

## License

[MIT](LICENSE), Copyright (c) 2026 dirichy.
