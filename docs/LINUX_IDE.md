# Linux IDE guide for Neovim

Start `nvim` in the project root. Run `:IDEHelp` to open this guide in a read-only split and press `q` to close it. Use Tab to complete commands.

In Normal mode, press the keys in a sequence one at a time. `Space` is the leader key. For `Space d Shift+P`, press Space, then d, then hold Shift while pressing p.

## Quick start

For a CMake project, select an existing build with `:ProjectProfile` or configure a new one with `:ProjectProfile Debug`. Choose an executable with `:ProjectTarget`, then press `Space c Shift+D` to build and debug it. To debug an existing executable without CMake, press `Space d g` and enter its path and arguments.

| Task | Command or keys |
|---|---|
| Inspect the compiler, compilation database, target, and test settings | `:ProjectInfo` |
| Check tools, plugin versions, language servers and editor settings | `:IDEHealth` |
| Inspect memory use, active and idle clangd instances, jobs and debugger sessions | `:IDEStats` |
| Restart clangd in the current project | `:CppRestart` |
| Toggle a breakpoint | `Space d m` |
| Select a saved debug profile for the current project | `Space d Shift+P` or `:DebugProfile` |
| Toggle local variables or add a watch expression | `Space d v` or `Space d w` |
| Stop debugging | `Space d e` |
| Browse tests in the current build | `:TestExplorer` |

## Projects and builds

| Command or keys | Action |
|---|---|
| `:ProjectSelect /path/to/project` | Open a new tab with its own working directory. Open a source file with `:edit` or the file tree. |
| `Space c p` or `:ProjectProfile` | List existing build directories in common locations. |
| `:ProjectProfile path` | Select an existing CMake build. Paths can be absolute or relative to the project root. If metadata is missing, Neovim runs CMake in the selected build directory. |
| `:ProjectProfile Debug` | Configure a generic CMake project in `build/Debug`. Other choices are `Release` and `RelWithDebInfo`. If the project requires custom dependencies or presets, configure it according to its build instructions first. |
| `:ProjectTarget` | Choose an executable to build, run, and debug. Use `:ProjectTarget name` to select it directly. |
| `:ProjectArgs [args...]` | Save program arguments for the selected target. Escape spaces within an argument with a backslash. Omit the arguments to clear them. Selecting a target also clears the arguments. |
| `Space c g` or `:ProjectReload` | Regenerate the compilation database and CMake File API metadata from the current cache. |
| `Space c b` or `:ProjectBuild` | Build the selected target. With no selection, build the default target. |
| `Space c Shift+R` or `:ProjectRun` | Build the executable and run it in an interactive terminal. |
| `Space c Shift+D` | Start GDB after a successful build. |
| `Space c i` | Install the current build under its configured installation prefix. |
| `:ProjectProfile auto` | Clear the saved profile and restore automatic detection. |
| `:CppBuildDir path` | Temporarily override the compilation database for clangd and clang-tidy. Omit the path to return to the selected profile or automatic detection. The build, target and arguments stay unchanged. |

Build, run, install and test shortcuts use the same project directory and task manager. For multi-configuration generators, use the interactive `:ProjectTarget` picker to choose the configuration. CTest results are kept separately for each configuration. Neovim stores the last selection for each project locally. In wide windows, the status line shows the selected directory name, launch target, and a running task indicator.

Selecting or reloading a profile clears the temporary database override shown as `[DB override]`. Save modified C, C++ and CMake inputs before building, including large headers. Changing the target or arguments during a build cancels the pending automatic launch.

Automatic detection prefers a matching active CMake Tools build, then a compilation database in the project root. If neither is available, Neovim uses the most recently modified compatible `compile_commands.json` in common build directories. The search covers `build`, `out/build`, their immediate subdirectories and top-level `cmake-build*` directories.

Use `:ProjectProfile path` to keep a specific build selected across sessions. If no build has been configured, `Space c g` can start CMake Tools to set up a preset.

Direct `:CMake*` commands use the plugin's shared preset and target. When working in several tabs, prefer `:ProjectBuild`, `:ProjectRun` and the project shortcuts. After editing and saving a CMake file, press `Space c g` to regenerate the build.

## Tasks and tests

| Command | Action |
|---|---|
| `:TaskRun cmake --version` | Run a noninteractive command in the project root. Neovim passes arguments directly to the executable. Use a script for pipelines, wildcards, or environment variable expansion. For an interactive shell, press `Space t t`. |
| `:TaskLog` | View the latest task's output. An open live view refreshes at most once every 150 ms and shows the latest 64 KiB. |
| `:TaskStop` | Stop an interactive program with Neovim job control. For background jobs, send SIGTERM to the process group. If the task is still running after 1.5 seconds, send SIGKILL. |
| `:TaskHistory` | Browse the last 12 tasks for this project in this session. Each log holds up to 512 KiB. |
| `:TaskRepeat` | Repeat the last external command. CTest runs refresh the report. Repeating a build does not launch GDB. Check the command before repeating an installation or file write. |
| `:TestExplorer` | Discover CTest entries on demand. Append a label such as `unit` or `integration` to filter the list. |
| `:TestAll` or `:TestAll unit` | Run tests that have already been built. An optional label limits the run. |
| `:TestFailed` | Rerun the failures recorded by CTest. |

The task manager allows one active job per project. Jobs in separate projects can run concurrently. Use `:CMakeStopExecutor` for tasks started directly through CMake Tools.

Failed tasks in the active project and tab send the last 4,000 lines to the quickfix list. Use `:copen`, `:cnext`, and `:cprev` to inspect errors. Background tasks preserve the active list. Return to the project, open `:TaskLog` or a log in `:TaskHistory`, and press `c` to load that task's diagnostics.

### Test Explorer

Press `Enter` to run the selected test, `a` to run all tests in the current filter, `f` to rerun failures, `l` to open the log, or `q` to close the list. One CTest entry can contain many GoogleTest cases. The list shows labels, elapsed time, and the most recent result for each entry. A disabled test shows `disabled`, a deliberate skip shows `skipped`, and a missing executable shows `notrun`. Results can predate your latest build. `Space c Shift+U`, `:TestFailed` and `f` share the same report and refresh open panels. Without Python 3, use `:TaskLog` for the latest output.

Use `Space c t` to run the GoogleTest case under the cursor, `Space c Shift+T` to debug it, and `Space c Shift+L` to debug the last individual failure in the current session. Use CTest when a test depends on environment variables, a working directory, or fixtures configured by CTest.

## Language server caching and recovery

When you run `:ProjectReload`, Neovim keeps the current clangd process if the compilation database is unchanged. It compares the contents of databases up to 512 KiB. For larger files it checks file identity, size and timestamps, so rewriting a large database can still cause a restart. Use `:CppRestart` to force a refresh after external changes.

After your first function or class lookup, `:IDEStats` shows the session totals for C++ document symbols. `cached` counts results served from the 12 most recently used buffer indexes. `joined` counts lookups sharing a request in progress. `sent` counts calls to clangd. These counters cover the custom C++ navigation and test commands only.

After the last attached buffer is unloaded, clangd stays available for three minutes. A hidden buffer can still be attached. Use `:BufferTrim` to unload eligible buffers. Set `vim.g.clangd_idle_ms` before detaching to change the delay in milliseconds or use zero to disable reclamation. A system header opened from a project can reuse its server.

An abnormal server exit triggers up to three retries after 1, 3 and 10 seconds. A minute without another crash resets the retry count. Use `:CppRestart` to retry manually. If you disabled clangd with `:LspStop`, enable it with `:LspStart clangd`. Inspect `:LspLog` if failures continue.

If lazy.nvim is missing, startup attempts a bounded installation and falls back to basic editing on failure. `NVIM_OFFLINE=1` skips the bootstrap download. Use `nvim --clean` to bypass the entire configuration.

## Save and restore a GDB session

Debug profiles are local to each project. A launch from `:GdbLaunch` belongs to the current source project, even when the program runs in a different directory.

Press `Space d Shift+P` or run `:DebugProfile` to choose a saved profile. If the project has none, Neovim follows the same build and debug steps as `Space c Shift+D`. If you specify an unknown profile name, Neovim warns you without starting GDB.

1. Pause the program and run `:DebugSave example`. Neovim saves ordinary code breakpoints, their conditions and enabled states, and watch expressions. Sessions started with `:GdbLaunch` or the IDE launch commands also save the executable, arguments and working directory.
2. After ending the session, run `:DebugProfile example` to launch the saved executable without rebuilding. If the profile contains only breakpoints and watches, start the program manually.
3. Once the program stops, run `:DebugRestore example`. Neovim merges breakpoints and watches into the active session. A breakpoint with the same location and condition is skipped. Watches are evaluated again, so use expressions without side effects.
4. Run `:DebugForget example` to delete the profile from this project. Save, restore and forget use `default` when you omit the name.

The Variables window remembers expanded rows until you close it. Changed values use the `DiffText` highlight group until the next successful refresh. Use GDB scripts for temporary breakpoints, hardware watchpoints, breakpoint command lists, thread restrictions, and hit counts. Neovim does not automatically load project Lua files or replay saved debug commands.

## Code quality and tools

| Task | Instructions |
|---|---|
| Format a file | Press `Space c f`. C and C++ use clang-format, Python uses Ruff, Lua uses StyLua, Shell uses shfmt, and CMake uses cmake-format. Automatic formatting on save is disabled. |
| Run static analysis | Save the file and run `:CppAnalyze`. clang-tidy checks the current file against the active compilation database. Inspect warnings with `:copen` or cancel with `:TaskStop`. |
| Detect memory errors and undefined behavior | `:CppSanitize` builds a separate ASan and UBSan target. Run the instrumented executable to collect diagnostics. |
| Inspect code coverage | `:CppCoverage path` runs gcovr on data from an instrumented program you have run. Omit the directory to use the current build. Open `:TaskLog` for the report. |
| Profile CPU usage | `:CppProfile` builds the target, runs it with its configured arguments under GNU gprofng, and reports function statistics in `:TaskLog`. Short programs may produce too few samples. Experiments are stored under `ide/profiles` in the state directory. |
| Manage Git changes | Press `Space g g` or run `:IDEGit` to open LazyGit. Gitsigns and Diffview remain available. |
| Browse local history | `:LocalHistory` restores a revision from the current buffer's undo history. The buffer changes immediately. Write it manually to persist the change. Persistent undo may omit external edits. |

## Preview local images

### Windows Terminal over WSL and SSH

Use Windows Terminal 1.22 or later. Connect from WSL using your usual SSH
command. The preview runs inside Neovim on the server and uses Sixel graphics.
Keep your existing terminal font. No Kitty environment override is needed.

| Task | Instructions |
|---|---|
| Preview the current file | Press `Space i p` or run `:ImagePreview`. The preview reads the saved file. |
| Preview a file from any editor window | Run `:ImagePreview path/to/diagram.svg`. Use Tab for file completion. |
| Refresh or return | Press `r` to redraw, or `q` or `Esc` to close the floating window. |

SVG files remain editable as XML. The preview also accepts PNG, JPEG and WebP.
Chafa runs on demand and reads local files only. Opening Markdown or starting a
debug session does not start the renderer.

Chafa renders SVG text on the server. The bundled launcher loads the regular
and bold faces of Noto Sans CJK SC through its own `fonts.conf`. If Chinese
labels appear as boxes on another Ubuntu server, install `fonts-noto-cjk`
there and press `r` in the preview. Terminal fonts do not affect SVG text.

If the float is empty, check the Windows Terminal version under **Settings →
About** and try a direct SSH session outside tmux or screen. Run
`:echo exepath('chafa')` to check the server installation. The user-level
copy is under `~/.local/share/nvim/ide-tools/chafa`. Its package versions and
checksums are listed in `ubuntu-packages.txt`. System updates do not update this
copy. On another machine, install Chafa 1.14 or later with SVG support.

### Kitty and Ghostty

Open a PNG, JPEG, or WebP file with `:edit path/to/diagram.png`. Snacks displays
the image in the current buffer. Use `Ctrl-^` to return to the previous buffer.
Automatic previews of Markdown links, math, and diagram blocks are disabled.

Run `:checkhealth snacks` to check terminal detection and ImageMagick for Snacks.
Its Kitty protocol check does not apply to `:ImagePreview`. If SSH hides the terminal
type, start Neovim on the remote host with the matching command below. Only use
an override when you know which terminal is running locally.

| Local terminal | Remote command |
|---|---|
| Kitty | `SNACKS_KITTY=true nvim diagram.png` |
| Ghostty | `SNACKS_GHOSTTY=true nvim diagram.png` |

The user-level ImageMagick installation under
`~/.local/share/nvim/ide-tools/snacks-imagemagick` supports local raster files.
Its package versions and checksums are listed in `ubuntu-packages.txt`.
System package updates do not update this private copy.

## Environment and local state

- Neovim uses English for editor messages. File encoding and input are unchanged. Terminal programs and project scripts retain their own language settings.
- Neovim appends `~/.local/share/nvim/ide-tools/bin` to its own `PATH`. Existing system tools take precedence. Install binaries for the target architecture when moving to a different machine. Node-based language servers require Node.js. Processing test reports requires Python 3.
- Language servers load on demand by file type. Plain text, Markdown, and logs do not start a server. JSON files larger than 256 KiB skip the JSON server. The CMake server provides documentation and completion. The build commands handle project configuration.
- Run `:echo stdpath('state')` to locate the state directory. Neovim stores project settings, program arguments, watches, and test results in plain JSON under `ide/`. Keep secrets out of arguments and watch expressions. Task history lasts for the current process only.
- See the [configuration layout](../README.md#directory-layout) for file locations, the [C++ workflow](CPP_IDE.md) for navigation and debugging, and the [performance guide](NVIM_PERFORMANCE.md) for editor settings and measurements.

## Verification and rollback

These historical measurements used Linux ARM64, Neovim 0.11.3, the same pseudoterminal dimensions and a 7,484-line C++ source file. The baseline used five runs per scenario. The configuration with deferred language server setup used seven. Values are medians. Resident set size (RSS) covers only the editor process.

| Metric | Before | After |
|---|---:|---:|
| Plugins at empty startup | 8 | 8 |
| Empty startup time | 39.93 ms | 40.60 ms |
| Empty editor RSS | 16.56 MiB | 16.56 MiB |
| Plugins with a C++ file | 18 | 18 |
| C++ startup time | 80.79 ms | 82.33 ms |
| C++ editor RSS | 39.56 MiB | 39.92 MiB |
| 120 jumps and redraws | 186.71 ms | 180.61 ms |

Scheduling and caching affect individual runs. An earlier version registered all language servers at startup and took 87.68 ms to open the C++ file. The current configuration defers setup by file type. The measurements show no consistent startup speedup.

Run these checks from the project root. Replace `src/main.cpp` with an existing source file. The smoke test uses a temporary directory, CMake, CTest, and a C++ compiler. It creates no files in the current project.

```bash
python3 ~/.config/nvim/scripts/tests/bench-nvim.py src/main.cpp --runs 7
nvim -l ~/.config/nvim/scripts/tests/check-ide.lua
```

To compare a previous configuration, extract a trusted backup into a temporary directory. Replace the archive path with a backup that contains `init.lua` at its top level. These commands keep the active configuration and Git index intact.

```bash
old_config=$(mktemp -d)
mkdir "$old_config/nvim"
tar -xzf /path/to/backup.tar.gz -C "$old_config/nvim"
diff -qr --exclude=.git "$old_config/nvim" ~/.config/nvim
XDG_CONFIG_HOME="$old_config" nvim
```

This changes the configuration directory for one session. Plugins, build caches and external tools are still shared.
