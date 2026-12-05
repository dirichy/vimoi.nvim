# 编辑、格式化与合并实录

只维护一段 [workflow.tape](workflow.tape)。[剧本](storyboard.md) 是来源；样例、按键和回放验证按已确认的剧本实现。
README 展示这张动画 WebP，MP4 保留原始清晰度，旧专项录制已移除。

演示包括宿主补全、真实长行 warning、联合格式化，以及静态、choice、动态各一处合并。
动态写回拒绝后，通过 quickfix 和 `gf` 找到共享模板，保存修复后自动刷新 diff。终点是保存 include、原 diff 清零。
录制配置仅高亮当前步骤的说明注释，不修改插件行为。

回放验证三处差异依次减少至零，choice 只出现一次；已解决区域折起，最终 diff 两侧完全折叠。

## 构建与查看

在仓库根目录运行：

```sh
# 录制、回放验证、WebP 转换、本地 README 和播放页。
VIMOI_DEMO_SCREENKEY="$PWD/.dev/plugins/screenkey.nvim" python3 docs/demos/build.py

# 只检查依赖和独立配置启动；不代替真实回放。
VIMOI_DEMO_SCREENKEY="$PWD/.dev/plugins/screenkey.nvim" python3 docs/demos/build.py --check

# 复用已有产物，只刷新播放页与本地 README。
python3 docs/demos/build.py --readme-only
```

产物集中在 `docs/demos/output/`，不纳入 Git：

| 文件 | 内容 |
| --- | --- |
| `workflow.mp4` / `workflow.webp` | 高清视频 / README 动图 |
| `workflow.png` / `workflow-*.png` | choice merge 封面及本轮关键画面 |
| `workflow.json` | 同次回放证据、实际编码参数和时长 |
| `workflow.log` | 启动、录制与转换的命令和输出 |
| `workflow-logs.zip` | Neovim、screenkey 和 LuaLS 日志，失败时也保存 |
| `index.html` | 本地播放页，附媒体、证据和日志链接 |

build 复用正式 README 正文，将媒体及日志地址换成本地相对路径，生成仓库根目录的
`README.local.md` 和 `README.zh-CN.local.md`；不要单独编辑它们。
Markdown 预览器不一定支持 MP4 内嵌，可直接用浏览器打开 `docs/demos/output/index.html`。

## 隔离与验证

初始化使用独立 source、target、chezmoi 配置、数据库及 Neovim 状态，不读取个人 dotfiles。
补全、LuaLS、Luacheck 和 StyLua 都是真实 provider；不注入诊断或伪造选择标签。
主模板与 target 保留未保存编辑，只保存 `.chezmoitemplates/edit_shared.lua`。

`verify.lua` 在同一次 TUI 会话里断言宿主补全 doc、warning 与格式化、三处 hunk 依次减少、一次 choice、
动态拒绝与 quickfix、实际跳转、include 保存后自动清零，以及最后 target 不变。
验证失败、证据缺失或编码失败都会使 build 失败；重录会清除旧主产物及不再使用的关键帧。
截图后保留 300ms 可见时间，让 VHS 完成抓帧；最后一帧之后才执行隐藏验证。

共享模板通过 `includeTemplate "edit_shared.lua" .` 引用，属于默认监听范围；普通 source 根目录中的
任意 include 文件不在默认监听规则内。跳转前另开 split，以保留原 diff 会话。

默认 `python3 tests/run.py` 先运行 Lua 测试，再调用同一 build；`--skip-demos` 只运行测试。
Lua 测试支持 Neovim 0.11+，录制使用 CI 固定的 Neovim 0.12 环境。

在 Codex 中运行测试须申请提权，在沙箱外执行（`sandbox_permissions = "require_escalated"`），
不需要 `sudo`。沙箱内真实 LuaLS 集成测试可能报 `Lua LSP did not initialize`；
相同测试在沙箱外可通过，具体受限机制尚未确定。全套测试及单独运行 `host_lsp.lua` 均按此要求执行，
不要通过延长等待、跳过测试或替换真实 LuaLS 绕过失败。

## 依赖、字体和样式

需要 Python 3、VHS、ttyd、FFmpeg / ffprobe、Chromium、Neovim、chezmoi、
LuaLS、Luacheck 和 StyLua。parser 与 query 由 [install-parsers.lua](install-parsers.lua) 按
[测试语言清单](../../tests/parsers.txt) 安装。缺工具时先安装，不替换真实 provider。

依赖插件为 TokyoNight、screenkey.nvim、blink.cmp、conform.nvim、nvim-lint。
默认从 Neovim data/lazy 目录加载；可用 `VIMOI_DEMO_TOKYONIGHT`、`VIMOI_DEMO_SCREENKEY`、
`VIMOI_DEMO_BLINK`、`VIMOI_DEMO_CONFORM`、`VIMOI_DEMO_LINT` 指定已安装目录。

CI 固定 Nerd Font v3.4.0 的 Regular / Bold / Italic / BoldItalic 四个文件。
本片包含英文代码和补全图标，使用 JetBrainsMono Nerd Font Mono。按 skill 约定不再做字体覆盖检查；
只有实际画面出现缺字或宽度异常时再处理。

[common/settings.tape](common/settings.tape) 定义蓝紫到玫瑰色边框、圆角与 TokyoNight Night。
背景来自 chezmoi-template.nvim 的 [style.tape](https://github.com/dpezto/chezmoi-template.nvim/blob/670ba83095ba6571f3125a5e5fd4118505a2c3c6/assets/tapes/style.tape)，
[backdrop.png](common/backdrop.png) 的版权与 MIT 许可见 [backdrop.LICENSE](common/backdrop.LICENSE)。

原始画面为 2560×1440、36 号字；实际 codec / fps 记录在验证 JSON。动画 WebP 从 MP4 转换为
1920×1080、20fps，使用 `libwebp_anim`、有损质量 80 和无限循环；保留高清 MP4。输入 45ms/字符，定位与切窗短停，doc、choice 等按阅读量停留。

## CI 与 Release

[Record demos](../../.github/workflows/demos.yml) 在 main 相关改动后或手动触发，复用同一测试和 build。
成功的 artifact 包含媒体、关键帧、验证报告、日志包、本地 README 和播放页；失败单独保留诊断 artifact。
回放与编码验证通过后，默认分支才向 `demos` prerelease 发布本轮媒体、JSON、构建日志和编辑器日志包，
覆盖固定附件名；它不是插件 latest release。本地 build 不上传，发布后检查附件地址。

正式 README 使用 `https://github.com/dirichy/vimoi.nvim/releases/download/demos/workflow.webp` 等固定地址；
本地 README 使用 output 中的文件。只有 CI 发布后远端链接才代表新版媒体。
