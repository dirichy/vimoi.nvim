# 模块职责整理与实测

## 当前 diff 批量操作与 hover 按键

全局入口默认不映射，模板 source 的 K 采用原生 LSP 相同的判断：保留已有按键和
自定义 keywordprg，可用 keymaps.hover 关闭或换键。output/target 沿用原生 LSP 默认值。
批量操作统一为当前 diff 的 api.put_all/get_all，方向与单 hunk put/get 一致；不接收路径，
不打开 diff 或提升 preview。普通文件沿用原生 :%diffput/:%diffget，模板复用既有静态合并核心。
旧 ReAdd 命令、API、setup.readd 和 keymaps.readd 已移除；下方历史整理记录中的名称保持原样。

## 当前结构：render 配置与模块命名

`diff.validate` 和中间版本的 `session.validate` 已统一为 `render.validate`，因为构造校验
属于共享渲染服务。旧 `diff` / `session` 配置会提示迁移错误；`api.diff` / `api.diff_files` 的单次 `validate` 参数保留，
仍覆盖共享 source session 的构造策略。

原 `lua/vimoi/gotmpl/` 同时包含渲染、窗口和写回逻辑，不能整体准确地称为 render。
内部模块按五个主要职责归组；顶层只保留 `init.lua`、`api.lua`、`blink.lua` 和 `health.lua`
这些配置、用户操作及 Neovim 集成入口。宿主格式化通过 format.formatter 同步函数接入统一 format。
顶层另有实验性 `parser.lua`，只提供
`collect_template_tags(source)`；它不实现 AST，也不模拟 Tree-sitter 的节点 API。

| 目录 | 模块与职责 |
| --- | --- |
| `core/` | `cli`、`job`、`watch` 管理 chezmoi 命令、任务与监听；`source` 统一源文件规则；`util`、`buffer_edits` 提供共享工具和局部字节修改 |
| `render/` | `init` 按 source session 管理 source 级校验、渲染、输出 buffer、防抖、缓存和订阅；`source_map` 管理模板结构、哨兵和位置映射 |
| `compare/` | `init` 统一打开 diff/preview，保存比较关系并解析当前显示窗口；`diff_hunks` 计算差异块及 source 投射；`native_diff`、`sync_scroll` 处理原生 diff 适配及滚动同步 |
| `merge/` | `init` 统一显式写回流程；`plan` 负责模板合并规划与转义 |
| `editor/` | `filetype`、`lazyload` 管理文件类型与加载；`highlight`、`host_highlight`、`diagnostic`、`goto` 管理高亮、诊断和导航；`format` 用 gotmpl 语法树整理行首标签缩进 |

`render/init.lua` 是共享渲染服务入口，直接加载为 `require("vimoi.render")`；
内部每个 source 的渲染状态仍称 session，相关类型和生命周期保持不变。
`compare/init.lua` 合并原打开入口与视图生命周期；`merge/init.lua` 保留写回入口。
两者直接实现逻辑，不增加转发模块。`require("vimoi.compare")` 与 `require("vimoi.merge")`
仍直接加载各自目录下的 `init.lua`。
`core/buffer_edits.lua` 被 session、preview 和 merge 共用，因此不归某个功能目录独占。
目录仅用于组织代码，不改变模块加载时机、共享状态所有权或取消/清理规则。

打开入口合并后曾从 24 个模块减为 23 个；文件规则独立后当前为 24 个模块。
不保留旧内部 require 路径的兼容入口。

上述职责调整阶段相对此前工作区净增 **5 行运行时代码**（7,056 → 7,061，包含空行、
注释和类型声明，不计测试、文档）：

- `core/source.lua` 集中 init 文件名、模板规则和路径语义，不初始化 Neovim filetype、
  不加载 CLI；`editor/filetype.lua` 复用同一规则表，仅处理 Neovim 检测、注册和宿主语言。
  CLI、render、merge、goto 直接使用规则模块。
- 原 `view/` 改为按对照功能命名的 `compare/`：preview 对照 source 与渲染结果，
  diff 对照 source 与 target。`compare/diff_hunks.lua` 是视图和合并共用的纯计算，
  与窗口实现分别维护。diff 关系按 tab 保存，窗口仅用于显示；preview 仍绑定双窗口。
  跳转到其他 buffer 不结束已初始化的 diff，窗口关闭先交给原生 closeoff，卸载比较
  buffer 则释放关系。不维护原生 diff 成员的影子集合；写回使用保存的 source-target。
- 无法定位的渲染错误直接作为第一行诊断展示，保留原始错误并注明位置不可用。
  重复刷新覆盖同一诊断，成功后自动清除；删除 `reported` 与 `render.report_error()`，
  不再维护通知去重状态。
- 自动诊断/高亮消费者的合并订阅、开关协调与清理仍留在 render。暂不新增消费者
  调度模块，避免为了依赖分层再引入生命周期协议。
真正的 `gotmpl` filetype、Tree-sitter parser 和 query 仍使用原名。
这轮整理不改变渲染算法，不据此声称性能提升。

## 模板标签格式化

`editor/format.lua` 负责格式化执行；`api.register` 按配置注册全局 `keymaps.format`（interactive）与 `format.format_on_save` 保存 hook（atomic），两项默认关闭。
独立解析 gotmpl 语法树；有语法错误或缺少 parser 时拒绝，不使用边界收集器降级。
按控制节点层级遍历，else/else if/end 属于原控制节点；define/block 正文也可整理。
对行首只有空白的第一个单行 action 修改缩进，保留尾部文本及同一行后续标签。
控制节点自己的 if/else/end 保持块层级；直接属于块正文的普通 action 增加一层，
break/continue/template 等子节点则沿语法树继承正文层级。左 trim 标签修改行首空格/tab，使用
外部缩进，并将表达式前的内部空白规范为一个空格；这些外部空白必然被当前标签
的左 trim 消除，因此不改变输出。非左 trim 标签保留外部空白，内部仅补足
`max(0, depth * width - outer_width)` 个额外空格；必需的一个分隔空格不计为缩进。
外部宽度超过目标时不删除输出空白。`outer_width` 在指定 buffer 上下文中调用
原生 `strdisplaywidth` 计算，遵循 tabstop/vartabstop，不手写 tab 展开规则。
只改空格/tab，不改换行或 trim 标记；至少保留一个内部空格以保持左 trim 有效。
该语法的 `{{-` token 包含后随空白，内部修改起点必须取实际分隔符字节长度，
不能直接使用 token 的结束位置。行首修改和内部修改按源码顺序生成字节编辑。
不改输出文本、表达式 token 或字符串，不执行用户模板。注释不能在 {{ 和 /*
之间插入缩进，因此保留其内部间距；仅带左 trim 的单行注释允许调整外部缩进。`format_text` 对传入
文本快照返回候选和字节修改，仅借助传入 buffer 计算 tab 显示宽度，不读取其文本
或修改 buffer。该函数为模块私有，由统一 api.format 的 gotmpl 步骤调用；旧的模板标签
Conform adapter 已删除。format.formatter 接收同步函数：模板传入可写渲染 buffer，普通文件直接传入原 buffer。
正常返回表示成功，false/错误或抛错停止后续步骤；仅模板草稿会在失败时丢弃。
函数自行调用 Conform、LSP 或其他工具；editor/format.lua 不再选择 provider、client 或超时。
命令通过共享
`buffer_edits.apply` 局部更新，保留 extmark 并合成一次撤销。测试独立执行原始和
格式化后的模板，对照不同条件、空/重复循环、define/block 与 trim 的输出。
语法树检查不替代 chezmoi 的函数和表达式验证。

## 简化配置、滚动与计时

以下是独立于上述模块迁移的一轮行为调整：运行时 Lua 从 **7,061 行减少到 6,913 行**，
净减 **148 行**，模块仍为 24 个。行数包含注释、空行和类型，不含测试、benchmark 与文档。

- `setup()` 只初始化一次，重复调用明确报错，配置修改后重启。删除固定/动态配置的
  区分、已有 session 的开关迁移和高亮模式切换时的全量刷新；初始化失败仍可重试。
  公共 setup 使用 `util.once(initialize, { repeat_error = "..." })` 明确拒绝重复调用；省略该选项的
  内部初始化仍保持幂等。
- source 到重复输出固定选第一次执行。基本双向行对应、范围高亮和滚动同步保留；
  视口只同步逻辑行偏移，不再追求精确屏幕行对齐，也不补偿多行展开的完整可见性。
  折叠、换行和文件边界使用 Neovim 原生行为。
- 删除 `last_profile`、cat/渲染时间戳以及打开流程中的计时参数。

端到端测量现在运行：

```sh
NVIM_LOG_FILE=/tmp/vimoi-compare-benchmark.log nvim --headless -n -i NONE -u NONE -l tests/compare_benchmark.lua
```

脚本自行建立临时 source、target、chezmoi 配置及 persistent state。关闭自动诊断和
宿主高亮，保留默认 cat 校验；分别测量 1 行、1,000 行模板的 diff 与 preview。
每组使用独立的新 source session，预热 2 次后记录 5 次并输出 JSON 中位数及样本。
计时从调用用户入口到视图和映射就绪，不包括 setup、源文件加载或屏幕绘制；
通过真实渲染结果校验，轮询间隔 1ms。可用 `VIMOI_BENCH_RESULT` 指定 JSON 输出路径。

这个脚本用于观察端到端 wall time；局部 CPU 和调用次数仍使用
`tests/render_cache_benchmark.lua`，构造校验使用 `tests/session_validation_benchmark.lua`。
脚本独立运行，比较版本时保持 fixture、配置和运行环境一致，不与测试或 LSP 并行。
本轮不据代码删减声称运行速度提升。

## 前一轮整理与性能记录

以下记录对应此前从 26 个模块整理到 24 个模块的版本，不是当前命名迁移的性能对照。

日期：2026-10-25；整理前基线为 `9a6c1c0`。用户操作 API 和配置保持不变。

## 保留的改动

- `vimoi.merge` 统一 put/get/re-add、路径分派、普通文件和模板的写回流程，取代
  `vimoi.readd` 与 `gotmpl.merge`。模板位置规划仍由 `gotmpl.merge_plan` 负责；
  打开 diff/preview、普通文件 re-add 都不加载规划模块。
- `diagnostic` 统一模板错误展示与宿主 LSP/nvim-lint 的投射、取消和清理，取代
  独立的 `host_diagnostic`。两个诊断 namespace 保留，关闭宿主诊断不会清空模板错误。
  诊断模块仍按需加载，不增加启动加载模块。
- `view.current()` 统一获取当前有效视图并清理失效绑定，供 toggle、fold、open 和写回使用。
  异步写入时的路径、正文和上下文检查保留，因为它们验证的是等待期间是否发生变化。
- 正常渲染将已经准备好的输入交给 `trace_async`。同一对象在回调前完成正文解码；
  如果等待期间出现新的字面文本编辑，则对最新 prepared 再解码，避免旧位置覆盖新内容。
- session 的临时快照共享源码位置/类型/属性与输出锚点的平行数组及 source/output 行索引。map 不缓存
  展开的 range 表；diff/诊断只投影查询附近的相邻哨兵，高亮只选择源码视口内的槽位。
  source/output 全文仍只在操作期间读取，不存入长期状态。

`lazyload` 保持不变。曾试合 `highlight` 与 `host_highlight`，但只少 5 行，
却会让非 rendered 模式在启动时也加载映射绘制实现，因此撤回。session/view、
source_map/merge_plan、diff_hunks/native_diff 的职责边界保留。
哨兵位置索引、查询复杂度和性能对照见 [哨兵位置索引](sentinel-map.md)。

运行时 Lua 模块从 **26 减为 24**；行数从 **7,043 变为 7,057**，净增 **14 行**。
统计包含空行、注释和类型声明，不计测试与文档。这次收益主要是减少入口、明确所有权和
复用已有计算结果，合文件本身不会大幅减少算法代码。本轮补查增加了少量范围查找和
类型说明代码，没有增加持久缓存或生命周期机制。

## 实测范围

原始记录见 [JSON](benchmarks/module-refactor-2026-10-25.json)。

启动测量比较两份 checkout，使用同一份 chezmoi fixture，固定在同一个允许使用的
CPU 上，交替执行 15 轮；记录从 require/setup 到返回的时间，不含 Neovim 进程启动。
所有高亮模式的已加载模块集合均保持一致。中位数如下，单位 ms：

| 模式 | 整理前 wall / CPU | 整理后 wall / CPU |
| --- | ---: | ---: |
| rendered | 19.33 / 4.88 | 19.34 / 4.86 |
| injection | 19.31 / 4.70 | 19.20 / 4.72 |
| disabled | 19.24 / 4.71 | 19.36 / 4.76 |

启动开销基本持平；这些小差异不作为加速结论。

首轮本地计算测量运行 5 个独立 Neovim；每个案例预热 33 次，记录 100 次，汇总各进程中位数。
先真实执行一次 chezmoi 获取骨架输出，随后通过 scheduled callback 返回相同骨架，
仅测准备、解码和 hunk 计算的 CPU 时间，不包含 chezmoi 执行或屏幕绘制。
旧实现忽略 prepared 输入及快照缓存字段，因而同一脚本可以比较两版。

| 模板 | 准备与解码 CPU：前 → 后 | hunk CPU：前 → 后 |
| --- | ---: | ---: |
| 8 个 action | 0.042 → 0.023 ms | 0.013 → 0.003 ms |
| 1,000 个 action | 1.261 → 0.619 ms | 0.419 → 0.042 ms |

实际 prepare/正文解码工作均从每次两遍降为一遍；等待期间产生新编辑时仍需要对最新
位置解码。普通小模板绝对节省很小，不能把上述比例当作整个渲染流程的加速比例。

当前版本可运行：

```sh
XDG_STATE_HOME=/tmp/vimoi-render-bench-state NVIM_LOG_FILE=/tmp/vimoi-render-bench.log \
  nvim --headless -n -i NONE -u NONE -l tests/render_cache_benchmark.lua
```

复现这轮历史对照时，请使用该轮版本的 benchmark 脚本；以 `9a6c1c0` 的 checkout
作为基线 cwd。当前脚本已迁移内部模块名称，不能直接在旧 checkout 中运行。

## 补查重复扫描

在首轮改动的工作区版本上继续检查，并保留以下调整：

- regions 利用 restore 已记录的连续执行序号生成，不再排序。空输出、循环和逆序 source
  对应仍按输出顺序保留；没有新增排序缓存。
- 每个 hunk 对已排序 regions 二分查找起点，并在超过末端时停止，避免遍历整张映射。
  边界使用严格小于/大于比较，保留零宽插入两侧的候选区域。
- 原生 diff 的行号投射直接使用 map.source_starts，不再为每个 hunk 扫描 source 文本。
- merge 规划直接复用 trace.output_starts；每个不同的隔离 target 仍单独计算自己的索引，
  没有把不同正文的索引混用。picker 候选标签使用 source 索引，只截取所在行，
  避免逐候选拆分全文。

补查基准和首轮基准的比较起点不同：补查的 before 已包含首轮缓存复用。
两版固定同一 CPU，交替运行各 5 个独立进程；稀疏案例每个进程预热 53 次，
记录 30 次，再汇总各进程中位数。最终基准独立运行，没有同时执行测试或 LSP。

1,000 个 action、每 10 行一个静态修改，共 100 个 hunk；单位为 CPU ms：

| 本地计算阶段 | 补查前 | 补查后 |
| --- | ---: | ---: |
| regions 构建 | 0.374 | 0.080 |
| 稀疏 hunk 投射 | 2.596 | 0.610 |
| 原生 source 行号投射 | 11.200 | 0.032 |
| merge 规划 | 20.328 | 6.412 |

regions 构建仍使用每进程 33 次预热、100 次记录。原生投射通过清空 view 的已投射
hunk 后调用 hunk_at 的回退路径测量，等价于 update 中的投射计算，不含原生 diff
协议的文件读写、窗口绘制或光标同步。规划结果校验为 100 个静态编辑、无跳过及候选。
8 个 action 的绝对节省很小，规划时间没有稳定优势。以上为局部工作量测量，
不能解释为整次 UI 渲染或真实 chezmoi 命令相同倍数的加速。


## 启动路径与按需查询

`setup()` 仍按原有顺序初始化本地状态，不新增运行时初始化入口或等待队列。
`chezmoi_source_dir` 默认遵循 XDG_DATA_HOME，`chezmoi_config_path` 默认遵循
XDG_CONFIG_HOME 并固定使用 chezmoi.toml；自定义路径、格式及 .chezmoiroot 后的
实际 source-state 目录由用户显式填写。路径在 setup 时规范化，CLI 每次显式传入
`--source` 和 `--config`，不运行 source-path 或 execute-template 身份查询。

普通 source/target 映射继续由 CLI 现有的缓存未命中重建负责，打开 source 时的
宿主类型识别也共享该缓存。watcher 和 init 映射使用同一份固定路径。
集成测试的公共 setup helper 统一提供隔离 fixture 的 source/config 路径；启动测试
验证 setup、文件名分类与无关文件不启动进程，以及 source 首次打开/命令触发时
按需调用 target-path，后续命中缓存。


2026-11-27 对照：同一 fixture、同一 CPU，交替运行两版，每版 15 个独立 headless
Neovim，禁用自动诊断与 rendered 高亮以隔离路径查询；无并行测试或 LSP 检查。
原始样本、版本、CPU 与 Lua 测量代码见
[JSON](benchmarks/startup-paths-2026-11-27.json)。中位数如下，单位 ms：

| 范围 | 修改前 | 修改后 |
| --- | ---: | ---: |
| require + setup wall | 18.27 | 2.98 |
| setup wall | 18.07 | 2.76 |
| setup 本地 CPU（不含 chezmoi 子进程） | 3.20 | 2.75 |
| 首次打开 source 至模板配置完成 wall | 11.58 | 11.73 |
| 首次 target-path 子进程 wall | 7.30 | 7.60 |

计时不包含 Neovim 进程启动或屏幕绘制。主要收益是取消两个子进程及其等待，
不是显著加速本地 CPU 计算；target-path 的按需行为与成本基本不变。fixture 的
chezmoi 查询比真实用户配置更快，不能将这里的绝对时间等同于用户报告的 70ms。


## watcher 的首次扫描

`watch.setup()` 只保存固定配置与注册 BufWritePost 兜底，不遍历 source 或分配 fs_event。
CLI 的 `run()` 和 `template_directories()` 在读取外部结果、填充缓存之前调用
`watch.start()`。后者覆盖补全/跳转不运行 CLI 的共享模板目录查询；其他运行结果缓存
都经由 run 填充，无须在每个缓存调用方重复管理监听。

是否已启动由 watch 自己持有，首次 start 复用原有 refresh；直接手动 refresh 也标记
已启动，避免下一次查询重复扫描。所有 watcher 分配失败时仍视为已尝试启动，保留原有
BufWritePost 兜底与手动 refresh 重试，不在每次查询时重试整棵树。无配置时的 start
不消耗首次启动机会，供内部模块独立测试和先于 setup 的纯查询使用。

扫描没有消失，而是从空白启动转移到首次实际使用；首轮查询按当前文件系统建立缓存，
因此 setup 后、首次使用前新增或修改的依赖不会被旧的缓存遮盖。


2026-11-28 实测使用同一真实 source 目录（非小 fixture），每版 15 个独立 headless
Neovim，固定 CPU、交替顺序，使用默认选项，测量期间无并行测试/LSP 检查。
[原始记录与脚本](benchmarks/watch-startup-2026-11-28.json)中的中位数如下，单位 ms：

| 范围 | 修改前 | 修改后 |
| --- | ---: | ---: |
| 空白 require + setup wall | 9.12 | 4.00 |
| setup wall | 8.81 | 3.68 |
| setup 本地 CPU | 8.78 | 3.67 |
| setup 后首次 watch.start wall | 已在 setup 扫描 | 4.70 |

两版均未启动 chezmoi。计时不包含 Neovim 进程启动或屏幕绘制；末行单独调用内部
watch.start 隔离扫描耗时，不是完整命令的端到端耗时。总扫描工作没有消失，只是
推迟到了真正使用插件时。本次 121 项测试通过，保留真实 Neovim library 的 LSP
全诊断检查仅有基线已有的两条 warning，无新增诊断。

## 功能模块按需加载

在上面的 watcher 延迟扫描版本上，继续只移动现有入口、删除重复注册；没有增加通用
loader、代理模块或全局初始化状态。当时启动保留 7 个模块（含 `vimoi` 本身）：配置、CLI
固定路径/缓存所有者、文件名规则、工具、文件类型入口、buffer 入口和命令/API 入口。
CLI 仍统一持有固定路径与缓存，不为了省下这部分很小的模块解析再拆配置层。

- 文件类型注册只走原生 `ftdetect/vimoi.lua`。其后缀/chezmoi 路径预筛选覆盖现有模板
  规则，最终判断仍由 core/source 提供；删除 editor/filetype 中重复的注册表和
  vim.filetype.add，避免 setup 提前加载 Neovim filetype 大表。
- `injection.lua` 独占自定义 query directive 的注册。原生 `plugin/vimoi.lua` 提前
  require 这个轻量模块，使 Markdown 的 gotmpl 代码块在 setup/任何 gotmpl FileType
  之前也能解析。未配置宿主语言时直接返回，不加载配置、高亮或渲染。
- detect 只返回类型和 on_detect，不因文件名匹配初始化高亮。原生 on_detect 在
  FileType 前执行 highlight.setup，复用同一个 injection 模块，也覆盖原生 plugin
  启动完成前显式配置模板的场景。高亮初始化复用 once，首次使用前已定义的用户颜色
  不被默认值覆盖。`tests/markdown_injection.lua` 覆盖普通 Markdown 首次打开，以及
  gotmpl → Markdown → Lua / markdown_inline 的嵌套注入。
- lazyload 的同一个 attach_template 同时处理 FileType 和 setup 前已存在的 gotmpl
  buffer，不重放事件。仅在自动诊断或 rendered 高亮开启时加载 render；显式 diff/
  preview 等入口继续自己 require 所需模块。
- render 首次加载时注册事件并接管已有 gotmpl buffer。每次建立自动订阅时从最终
  配置取开关，避免其他集成提前 require 时捕获默认配置。不再无条件加载
  host_highlight/source_map，只有需要发布渲染高亮时才加载。
- job 移到 CLI.run 内 require；watch 在首次命令/共享模板目录查询时加载，由 refresh
  使用 CLI 的固定路径和最终 watch 选项完成自身配置、兜底注册与首次扫描。

相对本轮开始的延迟 watcher 版本，生产 Lua 代码增加 58 行、删除 58 行，净增 0 行
（包括空行、注释、类型，不计测试和文档）。主要新增行用于复用 attach_template、
保留晚配置已有 buffer 的行为，以及确保原生 on_detect 的执行顺序。

独立性能对照使用同一 CPU，每版每种情况 15 个独立 Neovim 进程，交替运行；使用默认
功能选项，测量期间无并行测试/LSP 检查。首次 source 用同一隔离 fixture、配置与
目的目录，等待高亮配置及自动渲染 map 发布。基线为本轮开始的 watcher 延迟版本，
Lua 补丁、测量脚本和样本见 [JSON](benchmarks/lazy-startup-2026-11-28.json)。
中位数如下，单位 ms：

| 范围 | 修改前 | 修改后 |
| --- | ---: | ---: |
| 空白 require + setup，原生 filetype 未加载 | 3.96 | 0.84 |
| 同范围本地 CPU | 3.95 | 0.84 |
| 空白 require + setup，原生 filetype 已启用 | 2.95 | 0.76 |
| 首次打开 source 至自动渲染 map 发布 | 31.31 | 32.82 |

两版空白启动均没有 chezmoi 进程；首次 source 均运行 3 个进程。计时不含整个 Neovim
进程启动或屏幕绘制，不能等同于编辑器整体启动时间。收益是把未使用的功能从启动
路径移走，首次使用略慢，没有声称渲染算法本身变快。

最终验证：123/123 项 Lua 测试通过；保留真实 Neovim library 与全部诊断的 Lua LSP
检查仍只有此前已有的 return-type-mismatch 和 different-requires 两条 warning，无新增
诊断。新增测试覆盖未使用模块保持 unloaded、原生 on_detect 先于更早注册的用户
FileType parser、用户提前设置的高亮被保留，以及晚 setup 接管已有 gotmpl buffer
且不重复触发 FileType。

## 共享 output 的 FileType 所有权

source session 从创建起将 output 保持为普通、未列出的只读 buffer，在路径及来源标记
设置完成后统一设置宿主 filetype。只有首次确定类型、类型变化或 output 重建触发
FileType；诊断层不改 buftype，不重放事件，也不解除原生 client 绑定。
原生 LSP 自动绑定与诊断投射开关独立，client 随 output buffer 生命周期结束。
`tests/output_filetype.lua` 检查初始化顺序与事件计数，`tests/host_diagnostic_lsp.lua`
验证同一个 client 的 didOpen/didChange 及诊断更新不会重复触发 FileType。

## 宿主 hover

`editor/hover.lua` 由 api.hover 按需加载。沿用 session 的当前 map/output/client，
通过 first_output_span 仅为已执行的静态位置发请求；重复区域取第一次执行。请求按
client.offset_encoding 转换列，异步返回时校验窗口、光标、map 和 output changedtick。
原生 open_floating_preview 在源码上下文显示聚合文档，不把 output 的返回范围套到
source，不临时切换到 output 窗口。测试覆盖编码、静态范围、过期响应及真实 LuaLS。

## 宿主补全

`blink.lua` 聚合原有模板候选与 `editor/host_completion.lua` 的宿主候选，后者按
source 光标选择静态片段和首次执行，请求共享 output 的 LSP。直接转换明确的编辑
范围，不走全文 diff/re-add；`core/util.escape_template_text` 与 merge.plan 共用
字面量转义规则。候选携带校验闭包，避免 blink 深拷贝破坏 map 身份；接受前重新检查
版本及光标。resolve 只补充文档，不允许额外编辑或 command 绕过过滤。普通 snippet
由 blink 展开；解析和转义只在 execute 接受时运行，需要转义或带变量/choice 的 snippet
在接受时拒绝。

hover 在 tag 内通过 source_map.first_tag_output 查询相邻字面量哨兵包围的首次执行
输出；空哨兵区分相邻 tag，执行不相邻时不借用其他分支结果。预览复用缓存输出及宿主
语法浮窗，不发 LSP 请求，也不额外执行表达式。

## 编辑问题导航

`editor/quickfix.lua` 将 diff / host format 的映射拒绝项投射为源码 quickfix 条目，
按实际 source edits 修正部分写回后的位置，去重后打开并聚焦列表。仅在成功时清理
当前属于同一 source/operation 的列表；保留其他列表和历史。merge 与 format 的交互
wrapper 报告未写回项，render 不管理 UI。

`merge/apply.lua` 是批量与单 hunk put/get、host format 共用的唯一合并入口：
规划、按 atomic/interactive/partial 处理 choice、转义并重建 map，校验通过后分段写回 source。
交互选择由 `merge/choice.lua` 定位 source 候选及 target hunk、用原生 zv 展开折叠；
独立浮窗复用 source buffer，用 inline extmark 显示落点标签；固定顶部区域用临时
scratch buffer 展示提示和高亮的待插入内容。两区边框拼接，不依赖原 source 窗口尺寸。
原生 getchar 读取标签后关闭浮窗、清理标记（包括 Esc/Ctrl-C），顶部 buffer 随窗口销毁；
共享合并入口再检查快照，其他模式不显示标签。
render.edit_output 暂存 formatter 草稿并保护消费者，复用相同合并入口。收尾统一锁定
output 并使旧 map 失效，使用单次订阅从当前 source 调度异步刷新，无持续订阅者也会恢复。
刷新沿用 session 的骨架执行缓存，保留 output buffer 和 LSP 绑定；成功后发布新映射，
失败时保持失效。等待期间 preview 可能显示草稿，映射消费者暂停使用 output。
session 统一处理订阅回调的单次注销和异常报告；某个消费者抛错不会中断其余通知，
缓存首次通知也复用相同路径，避免恢复订阅因其他消费者异常而残留。
回调内再次编辑或发布新 map 时停止本轮通知，尚未通知的单次订阅保留到后续发布。
格式化的 mode 可由 setup 及单次 opts 覆盖，默认 atomic。
quickfix 由交互模式的 wrapper 报告，不属于合并核心。
