# C++ development in Neovim

Start Neovim in the project root. Press key sequences in Normal mode. For example, `Space c Shift+T` means Space, then c, then Shift and t together. Formatting is manual. During debugging, the source window supports single-key GDB commands.

Run `:IDEHelp` for the [Linux IDE guide](LINUX_IDE.md) covering projects, tasks, tests, and saved debug sessions. See the [C++ performance review](CPP_PERFORMANCE.md) for startup, memory, and scrolling measurements.

## Navigate code

| Keys | Action |
|---|---|
| `gd` / `gD` / `gr` / `K` | Go to the definition, go to the declaration, find references, or show hover documentation. |
| `]]` / `[[` | Move to the next or previous highlighted reference. Pause on an identifier until highlights appear. Use `Alt+n` or `Alt+p` to wrap around. |
| `Space c h` | Switch between a header and its implementation. |
| `Space c Shift+I` (uppercase i) | Place the cursor on a function name to list callers in the quickfix list. Press `Enter` to jump to a call site. |
| `Space c l` (lowercase L) | Open LSP Config to inspect language server settings. |
| `Space c Shift+O` | List direct function and method calls identified by clangd. Press `Enter` to jump to the call site, then `gd` to open the definition. |
| `Space c Shift+H` | Toggle inlay hints for parameter names and types in the current buffer. |
| `[m` / `]m` | Jump to the start of the previous or next function. |
| `[M` / `]M` | Jump to the end of the previous or next function. |
| `vaf` / `vif` | Select a function or its body. |
| `vac` / `vic` | Select a class or struct, or just its body. |
| `Space c r` / `Space c a` | Rename a symbol or show code actions. |
| `Space c f` | Format the current file. |
| `[d` / `]d` / `Space c d` | Go to the previous or next diagnostic, or show details for the current line. |
| `Space x x` / `Space u d` | List diagnostics or toggle their display. |

clangd updates signs and error underlines in Insert mode as soon as it reports the current edit. You can keep typing without saving or pressing `Esc`. Reports for older versions are ignored. On Neovim 0.11, the configuration shortens the default semantic highlighting delay from 200 to 140 ms when clangd is the only highlighting client. This lets clangd start parsing sooner after a pause. Parsing large files can still take several hundred milliseconds.

Function motions, text objects, and test detection request document symbols from clangd on demand. Neovim reuses the result until the buffer changes. Immediately after opening or editing a file, clangd may still be parsing it. Text objects wait up to 200 ms. Retry once clangd is ready.

`Space c Shift+O` scans only the current function using semantic tokens already supplied by clangd. It skips branches excluded by the current compiler flags and can miss macros, function pointers, and overloaded operators. For virtual calls, it identifies the call site. The implementation depends on the runtime type. If the list is empty, check whether clangd has finished parsing.

## Folding and large files

In regular C and C++ windows, nvim-ufo uses folding ranges from clangd and falls back to indentation. Run `:UfoInspect` to identify the active provider. The option `foldmethod=manual` is expected because nvim-ufo sets the folds directly.

| Keys | Action |
|---|---|
| `zc` / `zo` / `za` | Close, open, or toggle the fold under the cursor. |
| `zM` / `zR` | Close or open all folds. |
| `zv` | Open enough folds to reveal the cursor. |

C and C++ buffers combine clangd semantic highlighting with the [local rules](../syntax/cpp_fast.vim). Navigation and highlighting work the same way across regular files. The local rules cover the first 320 columns per line and simplify some complex macros and multiline strings.

Files larger than 1.5 MiB or averaging over approximately 1,000 bytes per line enter `bigfile` mode. Editing and search remain available. Neovim skips clangd, completion, syntax highlighting, automatic folding, and inline Git annotations.

- Run `:set filetype? syntax? foldmethod?` in a regular C or C++ buffer. Expect `c` or `cpp` for the file type and syntax, and `manual` for folding. `:echo b:current_syntax` should return `cpp_fast`.
- Use `gcc` to toggle a line comment or `gc` on a selection. Neovim's built-in commands may consult a bundled parser to determine the comment format.
- LazyVim's Tree-sitter plugins are [explicitly disabled](../lua/plugins/disabled.lua). This workflow requires no additional C or C++ parsers.

## Configure and build

Source files and headers in the same project share a clangd process. Use `:IDEStats` to inspect servers and `:CppRestart` to reconnect the current project. Idle servers are reclaimed three minutes after their last buffer detaches. Each project uses its own process and compilation database. CMake Tools loads when you open a CMake file, need to resolve multiple build directories, start a build task, or run a CMake command. Automatic target lookup on cursor movement is disabled. Use `:CMakeSelectBuildTarget` and `:CMakeSelectLaunchTarget` to select targets.

- Use `:ProjectProfile` to select an existing build for project shortcuts, tests and clangd. To choose a directory directly, use `:ProjectProfile path`. `:ProjectProfile auto` clears the saved selection. `:CppBuildDir path` temporarily overrides the compilation database for clangd and clang-tidy while preserving the build, target, and arguments. Run `:CppBuildDir` without a path to clear the override.
- Automatic detection prefers a matching active CMake Tools build, then a database in the project root, then the newest compatible compilation database in [common build directories](LINUX_IDE.md#projects-and-builds).
- After saving a CMake file, press `Space c g` to regenerate the build. Unchanged compilation databases can reuse the current clangd process. See [cache and recovery](LINUX_IDE.md#language-server-caching-and-recovery). Direct `:CMake*` commands use the plugin's own preset and target selection.
- Debugging after a build and locating the target for a single GoogleTest case require the CMake File API codemodel. If you have only a compilation database, run `:CMakeGenerate` to request target data through CMake Tools. `:GdbLaunch` works independently of CMake.

| Keys | Action |
|---|---|
| `Space c g` / `Space c b` / `Space c Shift+R` | Generate the build files, build the target, or run the program. |
| `Space c Shift+D` | Build the executable incrementally and start GDB on success. An explicit profile uses its target and arguments. Automatic mode prefers the CMake Tools launch target. |
| `Space c Shift+E` | Open Test Explorer for the current project. |
| `Space c Shift+U` | Rerun failures recorded by CTest. Build the latest code first. |
| `Space c t` | Build and run the GoogleTest case under the cursor. |
| `Space c Shift+T` | Build and debug the GoogleTest case under the cursor. |
| `Space c Shift+L` | Rebuild and debug the last individual GoogleTest failure in this session and build directory. |

The test shortcuts support `TEST`, `TEST_F`, `TEST_P`, and common typed and type-parameterized tests. Parameterized tests match a group of instances by name. The test source file must appear directly in the executable target's source list. Neovim runs the executable from the project root with a GoogleTest filter. Use CTest for tests that rely on a specific environment, wrapper, working directory, or fixture. After a failure, open the output with `:copen` and navigate errors with `:cnext` and `:cprev`.

`:CppSanitize` creates a separate Debug build under `asan-ubsan` in the selected build directory. It requires GCC or Clang with AddressSanitizer and UndefinedBehaviorSanitizer support. It builds only the selected executable. Run the new binary from that directory. The build inherits the compiler, some dependency paths, and `BUILD_TESTING`. Append `-DNAME=VALUE` options for other project settings.

## Debug with GDB

Press `Space d Shift+P` to select a [saved debug profile](LINUX_IDE.md#save-and-restore-a-gdb-session) for the current project. If there are no saved profiles, this shortcut builds and debugs the project target.

Press `Space d g` to start. On the first launch, enter the executable and arguments after `:GdbLaunch!`. Tab completion is available. Subsequent launches reuse the last program for the same working directory. Press `Space d m` to toggle a breakpoint before launch. If no breakpoints are set, Neovim tries to stop at the first statement of a single GoogleTest case or at `main` for a regular program.

Press `Space d d` for a manual launch with custom GDB options. Complete the command after `:GdbStartSingle gdb -q `, then use `start` or `run` in the console when ready. Single-key mode is enabled in the source window by default. Direct `:GdbStart` commands keep their original behavior.

| Keys | Action while the GDB bar is visible in the source window |
|---|---|
| `n` / `s` / `c` / `f` | Step over, step into, continue, or finish the current function. |
| `u305` then `Enter` | Run `until 305` in the current frame. Press `Esc` to cancel input. |
| `b` / `p` | Toggle a breakpoint or print a variable or selected expression. |
| `U` / `D` | Move up to the caller or down to a younger frame. |
| `Space d v` / `Space d w` | Toggle local variables or add or remove a watch expression. |
| `Space d f` / `Space d k` | Set a conditional breakpoint or show the call stack. |
| `Esc` / `Space d g` | Leave or resume single-key mode. |
| `Space d e` | End the debug session. |

### GDB signs

| Sign | Color in Terafox | Meaning |
|---|---|---|
| `` | Yellow | Current execution line |
| `󰍷` | Cyan | Breakpoint queued in Neovim before launch |
| `󰯰` | Orange | Regular breakpoint |
| `󰯳` | Orange | Conditional breakpoint |
| `` | Green | Breakpoint that prints a message and continues |
| `󰯰²` … `󰯰ⁿ` | Pink | Multiple breakpoint IDs on this line |

Use a Nerd Font in the terminal to display these icons. When execution stops on a breakpoint, the arrow takes priority. The breakpoint becomes visible again after execution moves to another line.

For a conditional breakpoint, press `Space d f` and enter the condition, such as `i % 100 == 0`. The logpoint icon identifies a GDB breakpoint whose command list includes `printf`, `print`, or `echo` and ends with `continue`, `cont`, or `c`. This check uses the commands reported by GDB's Python API. Standalone `dprintf` entries may be absent from that API.

### Inspect variables

While the program is paused, press `Space d v` to show local variables in the current frame. Press `Space d w` to watch an expression such as `items[i]` or `*current`. Watches appear at the top. Enter the same expression again to remove it. If an expression goes out of scope after you switch frames, its value cell shows the GDB message.

Neo-tree stays in the left sidebar throughout debugging. Press `Space e` to toggle it. Starting and stopping GDB leave the tree's visibility and position unchanged.

When you scroll quickly in a split source window, Neovim temporarily hides the default space markers and indent guides. They return after 130 ms of inactivity or when you resume typing. The wheel retains its normal speed and direction. Run `:let g:gdb_fast_scroll = v:false` to disable this behavior and `:unlet! g:gdb_fast_scroll` to restore it.

When the GDB console is at least 110 columns wide, Variables opens to its right. Press `Ctrl+w b` to focus Variables in the bottom right and `Ctrl+w k` to return to the source. If the console is narrower, Variables opens below the source.

For a taller Variables window beside the source, set `vim.g.gdb_variables_anchor = "source"` in `lua/config/options.lua` or run `:let g:gdb_variables_anchor = 'source'` before opening Variables. Run `:unlet! g:gdb_variables_anchor` to restore the default for the next panel.

If an existing session has source on the left, Variables on the right and GDB below, run the following command from the source window to move Variables beside GDB without restarting the program.

```vim
:call win_splitmove(winnr('l'), winnr('j'), {'vertical': 1, 'rightbelow': 1})
```

The Variables window displays two tables, `Watches` and `Locals`. The left column contains the expression or variable name. The right column contains its value. New structs, arrays, and containers start collapsed. A collapsed container shows only its type.

| Locals | Value |
|---|---|
| i | 0 |
| ▸ items | vector |
| ▸ results | vector |

- Resizing the window reflows the existing values without querying GDB. Long names and values wrap within their columns.
- Press `Enter` on `▸` to expand a row or on `▾` to collapse it. Entries such as `[0]` and `[1]` are element indices. The window remembers folds for structs and containers by field path as you step. Press `q` to close it.
- GDB reevaluates watches whenever execution stops. Use read-only expressions. Avoid `i++`, assignments, and function calls with side effects.

### Inspect a pointer

In either table, press `Enter` on a pointer marked `▸` to read its target. The address stays on the parent row. A struct expands into fields, and a scalar or another pointer appears on a `*` row. Each pointer requires a separate keypress, so you can follow linked structures one pointer at a time.

For example, if `current` points to a struct containing a vector named `items`, expand `current`, then `items`, then `[0]` to inspect the first object. You can also expand pointers stored inside the vector.

The first expansion requests the target asynchronously. Closing and reopening the same row reuses its data until the next refresh. Stepping, switching frames or changing the watch list clears pointer expansions. To track a field across stops, watch `current->count` directly.

GDB checks the pointer type before offering expansion. Null pointers, `void*`, function pointers and pointers to incomplete types have no arrow. A nonzero address can still be invalid. If GDB cannot read the target, the row shows its diagnostic.

### Step through large containers

After each stop, the Variables window waits 32 ms to combine refresh requests before querying the current frame asynchronously. While the bar shows `Previous values`, the table still contains data from the previous stop. Wait for the message to clear before reading the current values. A new stop invalidates pending results. If you switch tabs, a pending refresh resumes when you return.

Repeated `n`, `F6`, and console `next` commands continue to run. If another step starts before a query completes, the window discards that batch and updates the whole table once execution pauses.

| Query | Elements per array or container | Maximum print depth |
|---|---:|---:|
| Locals | 24 | 2 |
| Watches | 32 | 2 |
| Pointer expansion | 32 | 2 |

These limits apply only to the Variables window. GDB marks omitted data with `...` or `{...}`. Each pointer expansion gets its own print limits. Other folds reveal data already retrieved. Watches use `output` to avoid adding an entry to GDB's value history at every step.

The panel stores up to 4,096 pointer handles per refresh. Additional pointers display their addresses without an arrow. To inspect one directly, add it as a watch.

When stepping through a large array, use `Space d w` to watch `i` and `items[i]` separately. Press `Space d v` to hide locals and keep just the watches. To inspect more elements, run `print items` in the GDB console. If queries time out, narrow the expression to a field or an element.

### Troubleshooting rapid stepping

1. Stop pressing the step key. Press `Space d i` in the source window to interrupt execution. If GDB remains unresponsive, press `Space d e` and relaunch with the original command. Ending the session discards the current program state.
2. If you see `Recursive internal problem`, record the first preceding `internal-error`, the GDB version, and the last command. The recursive error alone cannot identify the cause.

For new sessions, the [GDB session adapter](../lua/ide/gdb/session.lua) loads a [GDB dispatch script](../scripts/gdb/nvim_dispatch.py). The plugin's background thread receives requests and uses [gdb.post_event](https://sourceware.org/gdb/current/onlinedocs/gdb.html/Threading-in-GDB.html) to schedule expression evaluation, stack frame queries, and breakpoint queries on GDB's main thread. The `-nx` flag remains available. If a plugin update triggers `GDB main-thread dispatch is disabled`, check whether the generated `gdb_init` still starts `nvim-gdb-init`. Standalone GDB sessions started in an external terminal skip this configuration.

Outside single-key mode, undo, search, and paste retain their usual bindings. Press `q` to close the window or `Q` to request confirmation when there are unsaved changes. Remote terminals use OSC 52. After a read timeout, Neovim uses a local copy. Run `:Osc52Retry` to try again. See the [global configuration and performance guide](NVIM_PERFORMANCE.md).

## Move the configuration to another machine

Copy the [configuration directory](../README.md#directory-layout) with its subdirectories intact. GDB loads `scripts/gdb/nvim_dispatch.py` during debugging, and `:IDEHelp` opens `docs/LINUX_IDE.md`. Install clangd, CMake, CTest, GDB, and the project's dependencies. Indentation folding works before clangd attaches. Function navigation, call lists, and test detection require clangd to be ready.
