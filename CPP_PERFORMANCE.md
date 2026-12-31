# Neovim C++ 配置性能审查

适用于当前 Linux ARM64、6 个逻辑 CPU、Neovim 0.11.3、clangd 18.1.3 和本机安装的 LazyVim 插件版本。日常操作见 [C++ 工作流](CPP_IDE.md)。修改配置后请新开 Neovim 会话，让插件加载顺序和 LSP 注册一起生效。

后续的[全局性能审查](NVIM_PERFORMANCE.md)记录了普通文本、Markdown、日志和终端剪贴板的优化。下文保留 C++ 专项测试时的数据。

## 同机测试

使用 `src/partitioner_v5_pipeline.cpp`，共 7,484 行、352,311 字节。优化前后分别运行 7 次空启动和 7 次文件启动，表中给出中位数。[逐轮测量数据](tools/cpp-benchmark.csv) 包含 28 个独立会话。

| 指标 | 原配置 | 当前配置 |
|---|---:|---:|
| 空启动就绪 | 57.7 ms | 43.0 ms |
| 空启动加载插件 | 18 | 10 |
| 空启动编辑器 RSS | 19.8 MiB | 17.6 MiB |
| C++ 启动就绪 | 100.4 ms | 73.1 ms |
| C++ 启动加载插件 | 23 | 19 |
| C++ 编辑器 RSS | 47.9 MiB | 43.6 MiB |
| LSP 首次连接 | 97.2 ms | 86.0 ms |
| 首次诊断事件 | 1,257.5 ms | 1,228.3 ms |
| 连续 120 次跳转并重绘 | 581.8 ms | 196.9 ms |

**收益最大的是快速浏览。** 相同跳转序列的总耗时降低约 66%。首次诊断仍需约 1.2 秒，主要分析工作发生在 clangd 内。启动就绪只代表编辑器加载完这一轮启动回调，补全和语义诊断可能稍后就绪。

### 如何复测

在工程根目录运行下方命令。脚本独立于启动配置，需要 Python 3、Linux 的 `script` 和 `timeout`。命令会交替启动空会话与文件会话，完成后自动退出。

```bash
python3 ~/.config/nvim/tools/bench-nvim.py src/partitioner_v5_pipeline.cpp --runs 7
```

- 使用 157 列、42 行的伪终端，关闭交换文件和 ShaDa 读写，隔离会话状态。启动计时从 `--cmd` 探针运行到 `VeryLazy` 后的首个调度回调。没有清空系统缓存或 clangd 索引。
- 空会话在就绪后 220 ms 采样，文件会话在 1,900 ms 后采样。RSS 只统计 Neovim 编辑器进程，clangd、GDB、编译器及其子进程单独占用内存。
- 每次向前跳 31 行，触发 `CursorMoved` 并执行 `:redraw`，共 120 次。这个测试比较事件处理与重绘成本，实际屏幕帧率还受终端、SSH 和其他进程影响。脚本只在所有样本都观测到首次诊断时汇总该项。
- 若比较其他机器或版本，先用相同终端尺寸、文件、工作目录和运行次数建立当地基线。单次结果会受 CPU 调度影响。

## 配置逐项审查

| 范围 | 发现和处理 | 可见变化 |
|---|---|---|
| [启动入口](init.lua) 和 [Lazy 配置](lua/config/lazy.lua) | Terafox 原先由插件和 LazyVim 各加载一次。改为只由 LazyVim 选用。图标和符号模块按需加载。保留现有版本选择和关闭自动检查的设置。 | 主题保持 Terafox。空启动不加载调试器、构建工具、Git 差异窗口和折叠引擎。 |
| [界面与渲染](lua/plugins/editor.lua) 和 [选项](lua/config/options.lua) | 关闭重复的快速预览、滚动动画和状态栏符号树。使用原生行号及符号列，状态栏刷新检查间隔为 80 ms。保留缩进线、状态栏、标签栏和诊断列表。 | 快速跳转立即定位。状态栏不再持续显示函数路径。保留 Git、诊断及 GDB 标记，同一行按优先级显示。 |
| [引用高亮](lua/config/references.lua) | 原先在每次移动时遍历两个命名空间的所有引用标记。改为普通模式光标停留时请求，响应到达后核对窗口、缓冲区、版本和位置。 | 快速移动时不会反复查询。上次高亮保留到下一次停留、进入插入模式或离开文件。`[[` 和 `]]` 仍可跳转。 |
| [C/C++ 导航](lua/config/cpp.lua) 和 [符号索引](lua/config/cpp_symbols.lua) | 初始文件的映射与注释格式在 FileType 阶段设置。符号索引首次使用时加载，内容未变时复用。保留只扫描当前函数的调用查询。 | 普通跳转异步执行。文本对象处于操作符等待状态，首次取符号仍可能等待最多 200 ms。 |
| [词法规则](syntax/cpp_fast.vim) | [C](syntax/c.vim) 与 [C++](syntax/cpp.vim) 直接加载轻量规则，避免先解析完整内置语法再切换。普通文件继续由 clangd 补充语义高亮和折叠。 | `:echo b:current_syntax` 显示 `cpp_fast`。每行前 320 列使用本地词法着色，超出部分仍可编辑。 |
| [clangd](lua/plugins/clangd.lua) 和 [工程配置](lua/config/cpp_project.lua) | 用 Neovim 0.11 原生 LSP 按工程根目录复用。每个 clangd 使用 `-j=3`，后台索引采用低优先级，文本变更合并窗口 200 ms。只记录错误级日志。 | 保留语义补全、clang-tidy 和后台索引。多个工程会各有一个 clangd，内存随工程数增长。可用 `:CppBuildDir` 单独切换。 |
| [CMake](lua/plugins/cmake.lua) 和 [构建任务](lua/config/cpp_tasks.lua) | 29 个 CMake 命令按需加载。移除未使用的执行器配置和移动光标时遍历构建目标的提示。保留配置文件保存时重新生成，以及异步构建、GoogleTest、CTest、Sanitizer 和构建后调试。 | 第一次使用命令会加载插件。存在多个编译数据库时也可能提前加载以读取当前预设。手动选目标用 `:CMakeSelectBuildTarget`。 |
| [Git](lua/plugins/git.lua) 和 [快捷键](lua/config/keymaps.lua) | Diffview 按命令加载。默认关闭行尾作者信息，可按 `空格 g h b` 临时查看。用 `:Gitsigns toggle_current_line_blame` 开启后等待 700 ms 显示。`gb`、`gB` 异步查询选中行的提交，避免同步读取插件私有全文件缓存。 | 当前行未提交或切换文件时不会跳到错误提交。未保存的编辑会作为 Git 的输入，不会写回源码。 |
| [补全与文件浏览](lua/plugins/editor.lua)、[文件树](lua/plugins/neo-tree.lua) 和 [片段](snippets/cpp.json) | 保留 Blink、现有 C++ 片段、FzfLua、Neo-tree 和原快捷键。Blink 参与 LSP 能力协商，打开 C++ 文件后可提前加载。 | 文件树、查找器、Diffview 和 Trouble 不必在普通编辑期间常驻。 |
| [调试入口](lua/plugins/cppdbg.lua)、[调度](gdb/nvim_dispatch.py)、[会话](lua/config/gdb.lua) 和 [变量表](lua/config/gdb_vars.lua) | 保留按需加载、GDB 主线程查询、32 ms 刷新合并、容器预览上限和差异重绘。未打开变量表时不自动读取局部变量。 | 沿用原来的启动命令、入口断点和单键调试方式。 |
| 大文件 | 大于 1.5 MiB 或平均行长超过约 1,000 字节时使用 `bigfile`。跳过语言服务、自动补全、语法高亮、自动折叠、行注释、缩进指示和 TODO 扫描。 | 优先保证打开、搜索和跳转速度。这些文件缺少普通源文件的 IDE 功能。 |
| 其他语言与基础配置 | Python、Lua、TypeScript、YAML 和 V 只在本机有相应可执行文件时注册服务。检查了插件锁文件、LazyVim extras、Neoconf、StyLua 和调试快捷键。未更新插件或添加常驻依赖。 | 保留手动格式化、4 空格缩进和 OSC 52。终端不支持读取剪贴板时可执行 `:set clipboard=` 改用内部寄存器。 |

## 如何定位新的卡顿

| 现象 | 优先检查 |
|---|---|
| 空启动变慢 | 用 `:Lazy profile` 查看启动阶段和最耗时的插件。与表中的空启动插件数量对照。 |
| 连续移动或输入变慢 | 查看 `:verbose autocmd CursorMoved` 和 `:verbose autocmd CursorMovedI`，确认未恢复逐次扫描的 `snacks_words` 或 `cmaketools` 回调。 |
| C++ 没有补全或跳转 | 先检查 `:set filetype?` 是否为 `bigfile`，再用 `:LspInfo` 检查 clangd。多个构建目录时可指定 `:CppBuildDir build/dev`。 |
| 只有按 `p` 粘贴卡顿 | OSC 52 读取超时后自动使用本地副本。终端恢复响应后用 `:Osc52Retry` 重试。 |
| 只有调试时变慢 | 按 `空格 d v` 切换局部变量，按 `空格 d w` 只观察必要字段。遇到 GDB 内部错误按[调试故障处理](CPP_IDE.md#快速单步时-gdb-卡住)记录第一条报错。 |

## 实际验证和边界

- 单项对照中，原配置的跳转重绘用时约 594 ms，单独停用移动时的引用扫描后约 253 ms，单独使用原生符号列后约 506 ms。单独移除 CMake 的移动回调约 598 ms，在当前目标数量下没有观察到明显加速。各项相互影响，不能将差值相加。
- 同一项目两个源文件共享一个 clangd。另一个工程用独立进程，切换后者的 Debug 和 Alt 编译数据库，原工程的进程号和编译参数保持不变。切换原工程时两个已打开的源文件都重新连接。
- 实测 C++ 成员补全、头文件切换、引用跳转、函数文本对象、折叠、文件树、文件查找和提交差异。约 1.9 MiB 的样例与超长单行文件均进入大文件模式。
- 独立 CMake 工程用 `空格 c D` 构建并进入 GDB，CTest 通过 1 个测试。原工程用 `v5_entries.gdb` 保留 8 个函数入口断点。开启局部变量表后，间隔 20 ms 连续发送 120 次 `n`，终端收到 120 次，源码光标与 GDB 停在同一行。
- 本轮没有覆盖从零构建大型工程索引、持续数小时的内存增长、所有 GoogleTest 宏和 Sanitizer 组合。重绘数据不能保证任何机器或工程都无卡顿。
