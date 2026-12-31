# Neovim Linux 开发手册

在工程根目录执行 `nvim`。按键中的「空格」为 Leader。随时执行 `:IDEHelp` 重新打开本文，按 `q` 关闭。命令行支持 Tab 补全。

## 当前 V5 工程

| 目的 | 操作 |
|---|---|
| 检查编译器、编译数据库、目标、测试开关 | `:ProjectInfo` |
| 查看工具路径和已连接的语言服务器 | `:IDEHealth` |
| 启动 8 个入口断点 | `:DebugProfile entry` |
| 启动全套入口断点 | `:DebugProfile full` |
| 打开调试菜单 | `空格 d P`，大写 P |
| 直接进入流程 | `:DebugProfile collect`、`:DebugProfile snapshot`、`:DebugProfile cut` 或 `:DebugProfile v5-forward` |
| 查看局部变量、观察表达式 | `空格 d v`、`空格 d w` |
| 结束调试 | `空格 d e` |
| 切回开发和测试目录 | `:ProjectProfile build/dev` |
| 查看单元测试 | `:TestExplorer unit` |

V5 的菜单还包含 `stages`、`flow` 和 `walk`，可使用 `examples/v5_stages.gdb` 内定义的流程命令。启动会选择 `build/v5-debug-case`，需要时生成 Debug 数据库和 File API，增量构建 `v5_debug_case` 后由 nvim-gdb 加载已有的 GDB 脚本。终端中仍可用 `./tools/v5-gdb entry`。只在信任项目脚本时执行这些命令。

**调试配置关闭了 BUILD_TESTING。** 测试前切回 `build/dev`。两个目录的编译选项不同，切换时会重连该工程的 clangd。

## Linux 工程与构建

| 命令或快捷键 | 用途 |
|---|---|
| `:ProjectSelect /path/to/project` | 新建标签页，使用标签页独立工作目录。用 `:edit` 或文件树打开源码 |
| `空格 c p` 或 `:ProjectProfile` | 列出常用位置的已有构建目录 |
| `:ProjectProfile build/dev` | 按项目根目录解析路径，支持绝对路径。选择已有 CMake 缓存，缺少元数据时原地运行 CMake |
| `:ProjectProfile Debug` | 通用 CMake 项目在 `build/Debug` 配置 Debug，也支持 Release、RelWithDebInfo。需要自定义依赖或 preset 时先按项目文档生成目录 |
| `:ProjectTarget` | 选择可执行目标。也可给出名称，如 `:ProjectTarget v5_debug_case` |
| `:ProjectArgs main` | 为选定目标保存参数，空格用反斜杠转义。无参数清空，重新选目标也会清空 |
| `空格 c g` 或 `:ProjectReload` | 根据现有缓存重新生成编译数据库和 CMake File API |
| `空格 c b` 或 `:ProjectBuild` | 构建所选目标。未指定目标时构建默认目标 |
| `空格 c R` 或 `:ProjectRun` | 先构建，再在交互终端运行 |
| `空格 c D` | 构建成功后用 GDB 调试 |
| `空格 c i` | 使用当前构建目录执行安装，会写入所配置的安装前缀 |
| `:ProjectProfile auto` | 清除保存的工程选择，恢复自动查找 |
| `:CppBuildDir 路径` | 仅在本次会话临时指定已有的编译数据库。无参数恢复本次会话的自动查找 |

显式配置下，以上快捷键和 `空格 c E` 使用同一构建目录。选中的配置和目标保存在本机，每个项目记住最后一次选择。状态栏在宽窗口显示当前目录名、目标和任务运行标志。自动模式下原先的 CMake Tools 快捷键继续可用。直接执行 `:CMake*` 用的是插件自身的 preset 和目标，可能与显式配置不同。保存 CMake 文件不会自行执行生成，修改后按 `空格 c g`。

## 任务和测试

- `:TaskRun cmake --build build/dev --parallel 3` 在项目根目录启动非交互任务。参数直接传给程序，不展开管道、通配符或环境变量。复杂命令建议写在项目脚本中。普通交互终端仍用 `空格 t t`。
- `:TaskLog` 查看最近任务的实时输出，`:TaskStop` 向进程组发送 SIGTERM，1.5 秒后对仍在运行的任务发送 SIGKILL。每个工程同时一个任务，不同工程可并行。此管理范围包括新任务和自定义构建、测试，原生 CMake Tools 仍使用 `:CMakeStopExecutor`。
- `:TaskHistory` 查看本次会话最近 12 个任务。每个日志上限 512 KiB，运行中显示最近 64 KiB。只在打开日志时刷新，刷新间隔至少 150 ms。失败时使用 Quickfix 显示最后 4,000 行。用 `:copen`、`:cnext`、`:cprev` 查看。切换工程后不会跳回原工程的错误行。
- `:TaskRepeat` 重跑最后一条外部命令。不会重放后续调试、测试报告更新等操作。对安装、写文件等有副作用的命令请先检查日志。
- `:TestExplorer` 按需读取 CTest 注册表。可追加标签，如 `unit`、`integration`。按 Enter 精确运行当前项，`a` 运行列表范围内的测试，`f` 重跑 CTest 记录的失败项，`l` 看日志，`q` 关闭。显示最近一次运行结果、耗时和标签。记录按构建目录保存，旧结果可能对应上一次编译。
- `:TestAll` 或 `:TestAll unit` 运行已构建的测试。`:TestFailed` 重跑最近失败项。先构建所需测试程序。列表按 CTest 注册项展示，一个注册项可能包含多个 GoogleTest。
- `空格 c t`、`空格 c T`、`空格 c L` 仍可运行光标所在的单测、调试该单测、调试本次会话最近失败的单测。环境变量、工作目录或夹具由 CTest 配置时，请走 CTest 入口。

## GDB 会话

程序暂停并稳定后执行 `:DebugSave graph`，保存当前代码断点、条件、启用状态和观察表达式。通过 `:GdbLaunch` 或 IDE 调试入口启动时还会记录程序、参数及工作目录。用其他命令直接启动的会话可只保存断点和观察项。

1. 重启后执行 `:DebugProfile graph` 打开已保存的程序。它使用现有二进制文件，在 main 停下。需要重新构建或执行 V5 脚本时请使用对应构建或脚本入口。
2. 程序暂停后，执行 `:DebugRestore graph` 将断点及观察项合并到当前会话。已有相同位置和条件的断点会跳过。观察表达式将重新求值，建议只保存无副作用的表达式。
3. `:DebugForget graph` 删除该记录。未填写名称时，保存、恢复和删除使用 `default`。变量表的展开状态只在本次窗口内保留。变量值变化时使用 DiffText 高亮，下一次成功刷新时重新比较。

仅保存普通、非临时代码断点。硬件观察点、断点命令列表、线程限制和命中次数等复杂配置请继续写在 GDB 脚本里。不会自动加载工程中的 Lua 配置或自动恢复调试命令。

## 质量检查和工具

| 功能 | 用法 |
|---|---|
| 手动格式化 | `空格 c f`。C/C++ 使用 clang-format，Python 使用 Ruff，Lua 使用 StyLua，Shell 使用 shfmt，CMake 使用 cmake-format。保持关闭保存时自动格式化 |
| 静态检查 | 保存后执行 `:CppAnalyze`，clang-tidy 使用当前数据库检查该文件。耗时较长可用 `:TaskStop`。警告可在 `:copen` 查看 |
| 内存和未定义行为 | `:CppSanitize` 在独立目录构建 ASan + UBSan 目标，仍需运行该程序才能获得报告 |
| 覆盖率 | `:CppCoverage 数据目录` 使用 gcovr 读取已插桩并执行过的覆盖率数据，不加路径时使用当前构建目录。用 `:TaskLog` 看结果 |
| CPU 性能采样 | `:CppProfile` 先构建，再使用 GNU gprofng 执行目标和参数，查看 `:TaskLog` 中的函数统计。极短程序可能没有有效样本。实验数据保存在状态目录的 `ide/profiles` |
| Git | `空格 g g` 或 `:IDEGit` 按需打开 LazyGit。保留 Gitsigns 和 Diffview |
| 本地历史 | `:LocalHistory` 选择当前缓冲区已有的撤销版本。选择会改变缓冲区，不会自动写盘。持久撤销不涵盖所有外部修改 |

## 环境和复测

- 工具安装在 `~/.local/share/nvim/ide-tools`，只把其 bin 目录附加在 Neovim 进程的 PATH 末尾。系统工具优先。迁移机器时须重新安装对应架构的命令行工具。Node 类语言服务器需要 Node.js，测试报告处理需要 Python 3。
- 语言服务器按文件类型加载。普通文本、Markdown 和日志不会启动这些服务器。JSON 超过 256 KiB 时跳过 JSON 语言服务器。CMake 语言服务器用于文档和补全，不负责项目生成。
- 使用 `:echo stdpath('state')` 查看本机状态根目录。其下 `ide/` 中的工程设置、程序参数、观察表达式和测试结果以明文 JSON 保存。请勿将密钥写入启动参数或观察表达式。任务历史不跨进程保存。
- 回归检查可执行 `nvim -l ~/.config/nvim/tools/check-ide.lua`。使用临时目录和真实 CMake、CTest、C++ 编译器，不在当前工程生成文件。性能测试命令见 [全局性能说明](NVIM_PERFORMANCE.md)。

## 本机验证和回退

在 Linux ARM64、Neovim 0.11.3 下使用同一伪终端和 `src/partitioner_v5_pipeline.cpp`。调整前各 5 次启动，启用按文件类型加载后各 7 次。下表是中位数。内存只统计 Neovim，加载语言服务器的进程和工具占用另计。

| 项目 | 调整前 | 调整后 |
|---|---:|---:|
| 空窗口插件数 | 8 | 8 |
| 空窗口就绪 | 39.93 ms | 40.60 ms |
| 空窗口 RSS | 16.56 MiB | 16.56 MiB |
| C++ 插件数 | 18 | 18 |
| C++ 就绪 | 80.79 ms | 82.33 ms |
| C++ RSS | 39.56 MiB | 39.92 MiB |
| 120 次跳转重绘 | 186.71 ms | 180.61 ms |

不同批次会有调度和缓存差异。初版一次注册所有语言时 C++ 就绪测得 87.68 ms，随后已按文件类型延后加载。没有看到一致的启动提速。可以用以下命令在当前工程复测。

```bash
python3 ~/.config/nvim/tools/bench-nvim.py src/partitioner_v5_pipeline.cpp --runs 7
nvim -l ~/.config/nvim/tools/check-ide.lua
```

调整前的配置快照在 `~/.local/state/nvim/backups/ide-linux-SclcnC2e.tar.gz`。下面的命令把旧配置解压到一个新目录中供比对和临时启动，不会覆盖当前配置或 Git 索引。

```bash
old_config=$(mktemp -d)
mkdir "$old_config/nvim"
tar -xzf ~/.local/state/nvim/backups/ide-linux-SclcnC2e.tar.gz -C "$old_config/nvim"
diff -qr --exclude=.git "$old_config/nvim" ~/.config/nvim
XDG_CONFIG_HOME="$old_config" nvim
```

旧配置不附加本次安装的专用工具目录。快照仅包含 Neovim 配置，工作区构建缓存、插件和外部工具独立存放。
