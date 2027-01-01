# Neovim configuration

Run `:IDEHelp` in Neovim to open the [Linux IDE guide](docs/LINUX_IDE.md). For C++ navigation, breakpoints and variable inspection, see the [C++ guide](docs/CPP_IDE.md).

## Directory layout

Run `:echo stdpath('config')` to find the active configuration. [init.lua](init.lua) starts [LazyVim](https://github.com/LazyVim/LazyVim) through [lazy.lua](lua/config/lazy.lua). C and C++ navigation loads on `FileType`. [Reference highlighting](lua/editor/references.lua) loads on `LspAttach`. IDE commands load their handlers on first use.

| Path | Contents |
|---|---|
| [lua/config/](lua/config/) | Startup, editor options, global mappings, autocommands and theme colors |
| [lua/plugins/](lua/plugins/) | Plugin settings and loading rules. [lazy-lock.json](lazy-lock.json) records plugin revisions. |
| [lua/editor/](lua/editor/) | Buffer management, clipboard, search, Git, reference highlighting and image previews |
| [lua/ide/](lua/ide/) | [Command registration](lua/ide/commands.lua), [task execution](lua/ide/tasks.lua), saved state and [health checks](lua/ide/stats.lua) |
| [lua/ide/cpp/](lua/ide/cpp/) | C and C++ navigation, symbol lookup and clangd lifecycle |
| [lua/ide/project/](lua/ide/project/) | [Project commands](lua/ide/project/init.lua), CMake builds and tests |
| [lua/ide/gdb/](lua/ide/gdb/) | Debugger controls, launch profiles, session management and variable inspection |
| [syntax/](syntax/), [after/ftplugin/](after/ftplugin/), [snippets/](snippets/) | Syntax rules, file type adjustments and code snippets |
| [scripts/gdb/](scripts/gdb/), [scripts/tests/](scripts/tests/) | GDB Python extension, smoke tests and performance checks |
| [docs/benchmarks/](docs/benchmarks/) | Historical measurements for the [C++](docs/CPP_PERFORMANCE.md) and [editor](docs/NVIM_PERFORMANCE.md) performance reviews |

## Where to make changes

| Change | Files |
|---|---|
| Editor defaults and shortcuts | [Options](lua/config/options.lua), [global mappings](lua/config/keymaps.lua) and [autocommands](lua/config/autocmds.lua) |
| Theme and interface | [Terafox colors](lua/config/colors.lua) and [UI plugins](lua/plugins/ui.lua) |
| Search and history | [Shared search filters](lua/editor/search.lua), [Neo-tree](lua/plugins/neo-tree.lua) and [Git line history](lua/editor/git.lua) |
| Completion, formatting and folding | [Editing plugins](lua/plugins/editor.lua). Check [disabled plugins](lua/plugins/disabled.lua) before enabling a LazyVim default. |
| Language servers and diagnostics | [Server settings](lua/plugins/lsp.lua) and [clangd updates and recovery](lua/ide/cpp/clangd.lua) |
| C++ motions and highlighting | [Buffer mappings](lua/ide/cpp/navigation.lua), [document symbols](lua/ide/cpp/symbols.lua) and [local syntax rules](syntax/cpp_fast.vim) |
| Project roots, builds and tests | [Workspace detection](lua/ide/project/workspace.lua), [CMake integration](lua/ide/project/cmake.lua), [build actions](lua/ide/project/build.lua) and [CTest and GoogleTest](lua/ide/project/tests.lua) |
| GDB launch and controls | [Plugin launch keys](lua/plugins/gdb.lua), [GDB commands](lua/ide/gdb/init.lua), [profiles](lua/ide/gdb/profiles.lua) and [single-key mode](lua/ide/gdb/source.lua) |
| Breakpoints and inspection | [Breakpoint signs and actions](lua/ide/gdb/breakpoints.lua), [watches](lua/ide/gdb/watches.lua) and [Variables window](lua/ide/gdb/variables.lua) |

## Adding a feature

- Put plugin declarations and load triggers in `lua/plugins/`. Keep global mappings in `lua/config/keymaps.lua` and buffer-local mappings with the feature that owns them.
- Use [commands.lua](lua/ide/commands.lua) to register a command. Its handler module loads when the command runs and receives the command name and Neovim's options table. Keep build decisions, subprocesses and file reads in the handler.
- Keep the global configuration independent of individual projects. Define custom build flags, presets and debugger scripts in the project that uses them. Store local build selections and [saved debug profiles](docs/LINUX_IDE.md#save-and-restore-a-gdb-session) by project root through [state.lua](lua/ide/state.lua).
- Use [StyLua](stylua.toml) for Lua formatting. Open Neovim in this directory and run `:!stylua --check init.lua lua after scripts/tests` to check formatting without writing files.

## Verify a configuration change

Run the smoke test from any directory. The session test starts the installed configuration in a Linux pseudoterminal and uses temporary projects. It requires `script`, CMake, a C++ compiler, clangd and GDB with Python support, plus permission to debug a child process. Run it after updating nvim-gdb or CMake Tools. The benchmark accepts a path to an existing file. These commands leave the archived measurements unchanged.

```bash
nvim -l ~/.config/nvim/scripts/tests/check-ide.lua
nvim -l ~/.config/nvim/scripts/tests/check-session.lua
python3 ~/.config/nvim/scripts/tests/bench-nvim.py ~/.config/nvim/docs/CPP_IDE.md --runs 5
```
