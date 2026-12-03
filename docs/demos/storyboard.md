# 演示：编辑模板，再合并实际文件的修改

一段约一分钟的连续操作：target 已有修改，用户从编辑 Lua 模板开始，完成宿主补全、长行诊断与格式化，再打开 diff，依次处理静态修改、插入落点选择和 include 动态冲突。最后沿 quickfix 和 `gf` 找到共享模板，修改并保存，依赖追踪使 diff 清零。演示以名称、短注释、补全文档和 before/after 说明当前动作。

## 0. Setup

录制前准备独立的 chezmoi source、target 和配置，加载 LuaLS、blink.cmp、nvim-lint / Luacheck、Conform / StyLua。设置行长阈值与格式化列宽为 64、缩进为 2，`<leader>f` 调用 Vimoi 格式化，`<leader>e` 展开诊断。

准备 source `demo.lua.tmpl` 与共享模板 `.chezmoitemplates/edit_shared.lua`。`show_block` 和 `show_format` 均启用，嵌套模板标签保留待整理的缩进；`complete_host(text)` 的文档为 `Host completion: Lua LSP in templates.`。

以 source 的渲染文本生成 target，再加入两处修改：控制块边界新增 `print("Pick a label for this insertion")`，include 输出的值从 `"before"` 改为 `"after"`。共享模板中的原值保持 `"before"`。各区域用短说明注释隔开，使后续三处修改形成独立 hunk。

以上准备在开录前完成。开场画面为打开的 `demo.lua.tmpl`，宿主语言工具就绪。

## 1. 编辑 source

在 source 中定位 `complete_host("host")` 调用，停留约 1 秒后编辑函数名，通过 LuaLS 与 blink 接受宿主补全，文档停留约 2.5 秒。

## 2. 长行诊断与格式化

定位 `format_me`，停留约 1 秒，将列表从 `"format", "host"` 扩充为：

```lua
"format", "host", "and", "template", "together", "keep", "expressions", "intact"
```

所有值写在同一行，触发 nvim-lint / Luacheck 的行长 warning，展开诊断停留约 2 秒。

按格式化键，通过 `format.formatter(bufnr)` 调用 Conform / StyLua。Lua 列表展开，模板标签缩进整理，warning 消失。展示结果约 2 秒。

## 3. 打开 diff

想起 target 有修改，执行 `:VimoiDiff`，展开上下文浏览两侧约 2.5 秒。

画面有三处独立差异：刚编辑和格式化的静态代码、target 在控制块边界的新增行，以及 include 输出的 before/after 冲突。区域之间的短注释解释接下来的动作，并提供足够的 hunk 间隔。

## 4. 送出静态修改

在 source 定位 `format_me`，停留约 1 秒后按 `dp`。刚编辑的代码与格式进入 target，剩余差异从三处减为两处。

展示结果约 2.5 秒，再按 `zM` 折起已解决的上下文，停留约 0.6 秒。

## 5. 选择新增行的落点

定位下面的控制块，强调 `Choice preserves template blocks.` 注释：

```gotmpl
{{ if .show_block }}
print("Insert inside or after the block")
{{ end }}
```

target 在块尾多了一行 `print("Pick a label for this insertion")`。从 source 按 `do`，候选标签标出块内与块后的插入位置，停留约 2.5 秒后选 `a`，将新增行放入块内。

模板控制结构保留，剩余一处差异。展示结果约 2.5 秒，再按 `zM` 折起已解决区域。

## 6. 尝试合并动态内容

定位 `{{ includeTemplate "edit_shared.lua" . }}`，停留约 1 秒后按 `do`。

写回被拒绝，quickfix 聚焦到 include 调用，并说明这段输出来自动态模板内容。停留约 3 秒，读清原因和位置。相邻短注释说明 Enter、`gf` 和保存后的刷新行为，当前步骤的注释轻量高亮。

## 7. 跳转到共享模板

在 quickfix 按 Enter 回到 include，停留约 1 秒后关闭 quickfix。

在 source 上方开一个分屏并执行 `:diffoff`，原 source / target diff 留在画面中。定位 `edit_shared.lua` 文件名，停留约 1 秒，按 `gf` 打开 `.chezmoitemplates/edit_shared.lua`。

落点展示约 1.5 秒，文件内容为：

```lua
-- Edit, then save to refresh the diff.
local save_to_refresh_diff = "before"
```

## 8. 修复并完成合并

强调 include 文件中的保存说明。定位 `before`，停留约 1 秒，改为 `after`，随后执行 `:write`。

共享模板的依赖变化触发主模板重新渲染，最后一处 diff 自动消失，原 diff 两侧全部折起。画面停在已保存的 include 文件约 2.5 秒，合并完成。
