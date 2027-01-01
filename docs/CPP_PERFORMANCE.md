# Neovim performance review for C++

This review covers Linux ARM64 with 6 logical CPUs, Neovim 0.11.3, clangd 18.1.3, and the LazyVim plugins installed at the time of testing. See the [C++ workflow](CPP_IDE.md) for everyday use. Start a new Neovim session after changing the configuration so plugin loading and language server registration take effect together.

The later [global performance review](NVIM_PERFORMANCE.md) covers plain text, Markdown, logs, and the terminal clipboard. The measurements below are from the earlier C++ review.

## Benchmark results

The C++ source file contained 7,484 lines and 352,311 bytes. The table gives medians for 7 empty sessions and 7 file sessions per configuration. The [raw measurements](benchmarks/cpp-benchmark.csv) cover all 28 independent sessions.

| Metric | Before | After |
|---|---:|---:|
| Empty startup time | 57.7 ms | 43.0 ms |
| Plugins at empty startup | 18 | 10 |
| Empty editor RSS | 19.8 MiB | 17.6 MiB |
| C++ startup time | 100.4 ms | 73.1 ms |
| Plugins with a C++ file | 23 | 19 |
| C++ editor RSS | 47.9 MiB | 43.6 MiB |
| First LSP attachment | 97.2 ms | 86.0 ms |
| First diagnostic event | 1,257.5 ms | 1,228.3 ms |
| 120 jumps and redraws | 581.8 ms | 196.9 ms |

**Rapid navigation showed the largest improvement.** The same jump sequence took about 66% less time. The first diagnostic still took about 1.2 seconds, with most analysis running inside clangd. Startup time measures completion of the editor's initial callbacks. Completion and semantic diagnostics may become available later.

### Reproduce the benchmark

Run the following command in the project root, replacing `src/main.cpp` with an existing C++ file. The standalone script requires Python 3 and the Linux utilities `script` and `timeout`. It alternates between empty sessions and file sessions, then exits automatically.

```bash
python3 ~/.config/nvim/scripts/tests/bench-nvim.py src/main.cpp --runs 7
```

- Each session uses a pseudoterminal with 157 columns and 42 rows, isolated state, and no swap or ShaDa files. Timing starts at the `--cmd` probe and ends at the first scheduled callback after `VeryLazy`. System caches and the clangd index remain intact.
- The script samples empty sessions 220 ms after startup and file sessions 1,900 ms after startup. The archived RSS column covers Neovim. The current script also reports the sum of direct clangd child processes’ RSS on Linux. Shared memory may be counted more than once and background indexing affects the sample. GDB and compiler memory are separate.
- Each run jumps forward 31 lines, triggers `CursorMoved`, and calls `:redraw` 120 times. This measures event handling and redraw costs. Terminal performance, SSH, and other processes also affect the visible frame rate. The script reports the first diagnostic time only when it observes the event in every relevant sample.
- When comparing other machines or versions, establish a local baseline with the same terminal dimensions, file, working directory, and run count. CPU scheduling affects individual runs.

## Configuration review

| Area | Changes and rationale | Effect |
|---|---|---|
| [Startup](../init.lua) and [lazy.nvim](../lua/config/lazy.lua) | Both the theme plugin and LazyVim used to load Terafox. LazyVim now loads it once. Icon and symbol modules load on demand. Version selection is unchanged and automatic update checks remain disabled. | The theme stays the same. Empty sessions skip the debugger, build tools, Git diff viewer, and folding engine. |
| [Rendering](../lua/plugins/ui.lua) and [options](../lua/config/options.lua) | Disabled redundant previews, scrolling animations, and the status line symbol tree. Enabled native line numbers and the sign column. The status line checks for updates every 80 ms. Indent guides, the status line, the tab line, and the diagnostics list remain available. | Jumps land immediately. The status line omits the function path. Git, diagnostic, and GDB signs on the same line compete by priority. |
| [Reference highlighting](../lua/editor/references.lua) | The previous configuration scanned reference marks in two namespaces on every cursor move. Requests now run when the cursor rests in Normal mode. Responses are checked against the window, buffer, revision, and cursor position. | Rapid movement skips repeated queries. Highlights persist until the next pause, entry into Insert mode, or a file change. `[[` and `]]` still navigate references. |
| [C and C++ navigation](../lua/ide/cpp/navigation.lua) and [symbols](../lua/ide/cpp/symbols.lua) | The initial buffer receives its mappings and comment format at `FileType`. Document symbols load on first use and remain cached until the buffer changes. Call searches cover the current function only. | Ordinary jumps are asynchronous. Text objects in Operator-pending mode can wait up to 200 ms for the first symbol request. |
| [Syntax rules](../syntax/cpp_fast.vim) | The [C](../syntax/c.vim) and [C++](../syntax/cpp.vim) entry points load the local rules directly, skipping the full built-in syntax files. clangd supplies semantic highlighting and folding for regular files. | `:echo b:current_syntax` returns `cpp_fast`. Local highlighting covers the first 320 columns. Longer lines remain editable. |
| [clangd](../lua/plugins/lsp.lua) and [projects](../lua/ide/project/workspace.lua) | Neovim 0.11's built-in LSP client reuses one clangd process per project root. Each process uses `-j=3` and low-priority background indexing. Text changes are batched over 200 ms. Logging is limited to errors. | Semantic completion, clang-tidy, and indexing remain enabled. Memory use grows with the number of projects. `:CppBuildDir` switches the compilation database for one project. |
| [CMake](../lua/plugins/cmake.lua) and [build tasks](../lua/ide/project/build.lua) | Deferred loading for 29 CMake commands. Removed unused executor settings and target scans on cursor movement. Asynchronous builds, GoogleTest, CTest, sanitizers, and debugging after a build remain available. At the time of this run, saving a CMake file triggered regeneration. The current setup uses `Space c g`. | The first command loads the plugin. Multiple compilation databases can trigger an earlier load to read the selected preset. Use `:CMakeSelectBuildTarget` to select a target manually. |
| [Git](../lua/plugins/git.lua) and [line history](../lua/editor/git.lua) | Diffview loads on command. Inline blame is off by default. Use `Space g h b` for a single lookup or `:Gitsigns toggle_current_line_blame` to show blame after 700 ms. `gb` and `gB` query the selected lines asynchronously without reading the plugin's private full-file cache. | Uncommitted lines and buffer switches cannot send the cursor to an unrelated commit. Git receives unsaved text without a write to the source file. |
| [Completion and file browsing](../lua/plugins/editor.lua), [file tree](../lua/plugins/neo-tree.lua), and [snippets](../snippets/cpp.json) | Retained Blink, the C++ snippets, FzfLua, Neo-tree, and their mappings. Blink can load early for C++ to negotiate LSP capabilities. | The file tree, picker, Diffview, and Trouble can stay unloaded during ordinary editing. |
| [Debugger](../lua/plugins/gdb.lua), [dispatch](../scripts/gdb/nvim_dispatch.py), [controls](../lua/ide/gdb/init.lua), [session](../lua/ide/gdb/session.lua), and [Variables window](../lua/ide/gdb/variables.lua) | Retained on-demand loading, main-thread GDB queries, a 32 ms refresh delay, bounded container previews, and incremental redraws. Closed variable views skip automatic queries for locals. | Launch commands, entry breakpoints, and single-key debugging work as before. |
| Large files | `bigfile` mode applies above 1.5 MiB or an average line length of approximately 1,000 bytes. It skips language servers, completion, syntax highlighting, automatic folding, inline blame, indent guides, and TODO scanning. | Opening, searching, and navigating take priority. Some IDE features are unavailable. |
| Other languages and core settings | Python, Lua, TypeScript, YAML, and V servers register only when their executables are installed. The review covered the plugin lockfile, LazyVim extras, Neoconf, StyLua, and debugger mappings. Plugin versions and persistent dependencies stayed unchanged. | Manual formatting, 4-space indentation, and OSC 52 remain available. Use `:set clipboard=` for internal registers if the terminal cannot read the clipboard. |

## Diagnose slowdowns

| Symptom | First checks |
|---|---|
| Slow empty startup | Run `:Lazy profile` to identify expensive startup stages and plugins. Compare the loaded plugin count with the benchmark. |
| Slow cursor movement or typing | Inspect `:verbose autocmd CursorMoved` and `:verbose autocmd CursorMovedI` for `snacks_words` or `cmaketools` callbacks that scan on every move. |
| Missing completion or navigation in C++ | Check `:set filetype?` for `bigfile`, then inspect clangd with `:LspInfo`. With multiple build directories, use `:CppBuildDir path` to select the directory containing the compilation database. |
| Slow paste with `p` | After an OSC 52 read timeout, Neovim uses a local copy. Run `:Osc52Retry` when the terminal responds again. |
| Slow mouse scrolling over SSH | Keep Neo-tree on the left and Variables beside GDB. The [GDB source window](../lua/ide/gdb/source.lua) temporarily hides space markers and indent guides during fast scrolling in the source window. Run `:let g:gdb_fast_scroll = v:false` to compare and `:unlet! g:gdb_fast_scroll` to re-enable it. |
| Slow debugging | Toggle locals with `Space d v` and watch individual fields with `Space d w`. For a GDB internal error, record the first error as described in [Troubleshooting rapid stepping](CPP_IDE.md#troubleshooting-rapid-stepping). |

## Verification and limits

- In a split GDB source window, three vertical wheel events less than 55 ms apart trigger the temporary display change. The original settings return after 130 ms of inactivity, on the next keyboard input, or when leaving the window. Full-width windows and files visible in multiple windows keep their usual appearance. Neovim handles every wheel event directly.
- After 120 consecutive `next` commands in GDB, the 40-column Neo-tree sidebar left 169 columns for the source. GDB and Variables stayed below it. With fast scrolling enabled, output fell from 29.9 to 17.5 kB per wheel event, including the redraw when markers returned. Both settings received 240 events at 12 ms intervals near lines 278, 2200 and 3510 of the test source file. The final cursor and visible rows matched in all 11 scroll tests. Neovim CPU time averaged 1.67 and 1.92 ms per event with the feature off and on, respectively. These figures measure terminal output before SSH compression and server CPU time. Windows display latency was not measured.
- In a separate test with the same sidebar and source regions, hiding whitespace markers with `:setlocal nolist` reduced output from 29.9 to 21.8 kB per wheel event. Each setting was tested with 180 events. Indent guides stayed enabled.
- In a 210 × 58 terminal with GDB paused and locals visible, 270 mouse wheel events per layout averaged 31.2 kB of terminal output per event with Variables beside the source and 3.9 kB beside the console. The test scrolled in both directions near lines 200, 2200 and 3510 of the test source file at 12 ms intervals. The source stayed 40 rows high. These figures measure terminal output before SSH compression. They do not measure client rendering time.
- In isolated comparisons, jumps and redraws took about 594 ms with the original configuration, 253 ms with reference scans disabled, and 506 ms with the native sign column. Removing only the CMake cursor callback yielded about 598 ms, with no clear improvement at this target count. These changes interact, so their savings cannot be added.
- Two source files in the same project shared one clangd process. Switching a second project between two compilation databases preserved the first project's process ID and compiler flags. Switching the first project reattached both open source files.
- Checks covered C++ member completion, header switching, reference navigation, function text objects, folding, the file tree, file search, and commit diffs. A sample of about 1.9 MiB and a file with one extremely long line both entered large-file mode.
- In a separate CMake project, `Space c Shift+D` built the target and started GDB. One CTest test passed. In a separate debugging test, GDB retained 8 function entry breakpoints. With locals visible, the test sent 120 `n` commands at 20 ms intervals. The terminal received all 120 and the source cursor matched GDB's final line.
- The review did not cover a full cold index of a large project, memory growth over several hours, or every combination of GoogleTest macros and sanitizers. Redraw timings depend on the machine and the project.
