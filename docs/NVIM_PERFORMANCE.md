# Neovim configuration and performance guide

Restart Neovim to apply these settings to a new session. Open sessions keep their existing terminals and buffers. See the [C++ performance review](CPP_PERFORMANCE.md) for language-specific measurements and the [Linux IDE guide](LINUX_IDE.md) for project tasks, toolchains, and debugging. Each benchmark below describes the configuration used at the time.

## Quick reference

| Task | Command or keys | Behavior |
|---|---|---|
| Find project files or search their contents | `Space f f` or `Space s g` | Skip common build, dependency, and cache directories. |
| Search generated, ignored, or hidden files | `:FindAll` or `:GrepAll` | Include these files in the current search from the project root. The `.git` directory stays excluded. Results may include local environment files and large build outputs. |
| Inspect directory changes | `Space e` to open Neo-tree, then `H` or `R` | Toggle hidden entries with `H`. Press `R` to refresh after an external build or branch switch. |
| Inspect the commit for the current line | `Space g h b` | Show line blame on demand. Use `gb` for file history or `gB` for the commit diff. |
| Toggle inline blame | `:Gitsigns toggle_current_line_blame` | Off by default. When enabled, blame appears after the cursor rests for about 700 ms. Git change signs remain enabled. |
| Pin a file | `Space b p` | Toggle the Bufferline pin. To keep just this buffer loaded, use `:lua vim.b.keep_loaded = true`. |
| Unload hidden buffers manually | `:BufferTrim` | Immediately unload all eligible hidden buffers regardless of age, count, or batch size. Find the buffer number with `:ls` and reopen it with `:buffer number`. |
| Disable automatic unloading | `:lua vim.g.buffer_trim = false` | Applies to this session. Add the Lua assignment to [options.lua](../lua/config/options.lua) to persist it. |
| Retain more terminal output | In the terminal, press `Ctrl+\`, then `Ctrl+n` and run `:setlocal scrollback=10000`. | Only future output in this terminal is affected. Lines already discarded cannot be recovered. |

### Search and the file tree

The [search configuration](../lua/editor/search.lua) and [Neo-tree](../lua/plugins/neo-tree.lua) share directory filters. They skip `build`, `cmake-build-*`, `CMakeFiles`, `node_modules`, `__pycache__`, `.venv`, `.cache`, `dist`, and `target` by default. These rules also match source directories with the same names. Use `:FindAll` or `:GrepAll` to include them temporarily. Git file lists, compilation databases, and project ignore files remain unchanged.

- fzf-lua selects an available backend. File search prefers fd or rg. Content search prefers rg. By default, rg respects project ignore rules and skips hidden files in content searches. The fallback tools, system find and GNU grep, apply the directory filters above but may still return hidden or Git-ignored files.
- Neo-tree scans directories asynchronously, one level at a time. It hides Git-ignored entries by default and shows ordinary dotfiles. Per-directory file watchers are disabled. Writes in Neovim still trigger a refresh.
- The [UI plugins](../lua/plugins/ui.lua) include Noice, which-key, and Bufferline. Noice hides LSP progress while retaining diagnostics and errors. [mini.pairs](../lua/plugins/editor.lua) loads on first entry into Insert or Command-line mode. Bufferline loads on file access, buffer creation, session restoration, or a buffer switch command. Use `;` and `'` to cycle through buffers.

### Long editing sessions

[Automatic buffer unloading](../lua/editor/buffers.lua) runs when the cursor rests in Normal mode, at most once every 60 seconds. It considers only listed, loaded, named file buffers. The 32 most recently used buffers stay loaded. Other buffers become eligible after 15 minutes of inactivity. Each check unloads at most 3 buffers. Protected files can raise the total above 32. No extra timer runs between checks.

Protected buffers include files visible in any tab, the current window's alternate file, modified files, pinned files, files with pending GDB breakpoints, and buffers with `bufhidden` or `b:keep_loaded` set. Terminals and other special buffers are excluded. Both automatic and manual unloading pause during nvim-gdb sessions.

Unloading preserves the buffer number and list entry without writing to disk. Reopening the file reads it from disk and may trigger language server analysis. In-memory undo history or plugin marks can be lost. Pin important buffers first.

## Global settings

| Area | Behavior | How to adjust it |
|---|---|---|
| Plain text, Markdown, and logs | Viewing these files defers LSP setup and completion. Text and snippet completion become available in Insert mode. | [Language server setup](../lua/plugins/lsp.lua) checks file types and executables on `PATH`. To add a language, register its executable and file types in `optional`. |
| Remote clipboard | Copies use OSC 52. Reads wait up to 400 ms by default. If a register receives no terminal response, it uses the most recent local copy for the rest of the session. | Run `:Osc52Retry` and paste again. The terminal's own paste shortcut remains available. |
| Markdown | Syntax rules, wrapping, spell checking, and mappings are preserved. The backtracking engine is used only while loading Markdown syntax rules. The previous search engine is then restored. | Temporarily disable highlighting with `:setlocal syntax=OFF` and restore it with `:setlocal syntax=markdown`. See the [syntax entry point](../syntax/markdown.vim). |
| Terminals and splits | Resizing the terminal preserves manually sized sidebars and debug windows across tabs. New interactive shells retain 3,000 lines of scrollback. GDB retains 10,000. | Press `Ctrl+w =` to equalize the windows in the current tab. See the [window settings](../lua/config/autocmds.lua). |
| Idle updates | The status line checks for updates every 80 ms and refreshes every 2 seconds. Message checks run every 80 ms and notification updates every 100 ms. | Status and notification updates may lag slightly. Key handling is unchanged. See the [UI settings](../lua/plugins/ui.lua). |
| Plugin changes | The lazy.nvim timer that checked for configuration changes every two seconds is disabled. | Restart Neovim after editing plugin specifications. To restore automatic checks, set `enabled` to `true` under [change_detection](../lua/config/lazy.lua). |

### Clipboard timeouts

The `+` and `*` registers handle timeouts independently. Each fallback uses the last text Neovim wrote to that register, which may differ from the system clipboard. An empty local copy leaves nothing to paste. If the terminal requires approval or the connection has high latency, increase the timeout to 1.5 seconds for this session and retry.

```vim
:let g:osc52_timeout_ms = 1500
:Osc52Retry
```

For a terminal that allows clipboard writes only, use `:let g:osc52_timeout_ms = 0`. Copies still reach the terminal and pastes use local data immediately. To persist the setting, edit [options.lua](../lua/config/options.lua). See [clipboard.lua](../lua/editor/clipboard.lua) for the implementation.

## Second round of global performance tests

The baseline was the configuration after the first round. The old and new configurations alternated launch order. Each ran 5 times per scenario for a total of 30 independent sessions. Values show medians before and after the changes. See the [individual measurements](benchmarks/global-tuning.csv).

| Scenario | Loaded plugins | Startup time | Editor RSS | 120 jumps and redraws |
|---|---:|---:|---:|---:|
| Empty session | 10 → 8 | 28.66 → 40.98 ms | 17.43 → 16.43 MiB | — |
| Markdown document | 16 → 15 | 86.36 → 85.80 ms | 25.74 → 25.85 MiB | 316.89 → 308.79 ms |
| C++ source file | 19 → 18 | 80.21 → 78.33 ms | 43.70 → 41.72 MiB | 169.17 → 180.17 ms |

Neovim started in the project root in the same environment as the first round. File tests used the default 1,900 ms delay in [bench-nvim.py](../scripts/tests/bench-nvim.py). Empty sessions used `--idle` to measure CPU time for 5 seconds after startup. Median CPU time per second changed from 9.31 to 8.84 ms. Resident set size (RSS) covers only Neovim and excludes clangd and GDB. The first C++ diagnostic took 1239.31 → 1224.54 ms. Scheduling, caching, and background work affect short tests. These measurements cannot predict each frame's latency during extended editing.

Empty startup and C++ redraw times varied between runs. Each batch used separate processes. The table shows medians for each batch. After preliminary testing, Bufferline gained two more commands that trigger loading, and pin handling was updated for paths containing commas. The paired and verification runs used the final configuration.

| Batch | Empty startup time | 120 C++ jumps and redraws |
|---|---:|---:|
| `preliminary`, old then new, 5 runs each | 44.69 → 35.80 ms | 184.78 → 180.47 ms |
| `paired`, alternating, 5 runs each | 28.66 → 40.98 ms | 169.17 → 180.17 ms |
| `verify`, alternating, 24 empty and 8 C++ sessions per configuration | 45.08 → 40.71 ms | 194.06 → 182.64 ms |

Verification sessions exited 220 ms after empty startup. C++ sessions kept the 1,900 ms delay. The changes reduced the number of plugins and background tasks in empty sessions. Startup and redraw times showed no consistent improvement.

### Functional checks

- File enumeration ran 9 times per variant in the same project directory with alternating order. Timing covered command launch through receipt of the last filename. rg already respected `.gitignore` and returned the same 211 files in 4.27 → 4.40 ms. The system find fallback went from 15,004 files in 29.74 ms to 211 files in 1.81 ms. Both backends returned the same filtered file set. These times exclude fuzzy matching, previews, and terminal rendering.
- In a test directory without ignore rules, checks covered ordinary search, `:FindAll`, and `:GrepAll` with both rg and the find/GNU grep fallback. Results covered build directories, paths with spaces, and hidden files. Neo-tree checks covered `H` and `R`. The machine lacked fd, so that backend was untested.
- The buffer test opened 48 files and simulated more than 15 minutes of inactivity. The first automatic check unloaded 3 buffers. An immediate second check unloaded none. Manual cleanup left 8 protected buffers loaded and all 48 entries listed. Checks covered windows in other tabs, unsaved changes, pinned paths containing commas, pending breakpoints, individual buffer protection, and reopening files.
- Other checks covered switching buffers in empty and two-file sessions, automatic pairs in Insert and Command-line modes, one-time Git blame, toggling inline blame, and 3,000 lines of shell scrollback.
- The GDB launch test preserved 8 entry breakpoints, 10,000 lines of scrollback, and the Variables window. The test sent 70 `next` commands at 25 ms intervals. The terminal received all 70, the source cursor matched GDB's final line, and `Recursive internal problem` did not recur.

## First round of global performance tests

The test environment used Linux ARM64, Neovim 0.11.3, and a pseudoterminal with 157 columns and 42 rows. Each group started 5 independent sessions. The table shows medians before and after the changes. Startup timing ran from the `--cmd` probe to the first scheduled callback after `VeryLazy`. RSS covers Neovim alone. After a 550 ms delay, the test performed 120 jumps and redraws, advancing 31 lines each time and wrapping at the end of the file. See the [50 individual runs](benchmarks/global-benchmark.csv).

| Scenario | Startup time | Editor RSS | 120 jumps and redraws |
|---|---:|---:|---:|
| Empty session | 45.4 → 44.0 ms | 17.6 → 17.3 MiB | — |
| Plain text, 3,000 lines | 88.8 → 75.5 ms | 24.0 → 21.2 MiB | 117.5 → 116.7 ms |
| Markdown document, 1,158 lines | 106.2 → 86.9 ms | 28.1 → 25.6 MiB | 435.9 → 317.8 ms |
| JSON, 2,500 records | 125.0 → 114.0 ms | 23.3 → 21.5 MiB | 147.3 → 144.0 ms |
| Log, 120,000 lines | 75.4 → 66.1 ms | 29.1 → 25.7 MiB | 56.3 → 51.5 ms |

After the first round, an empty session loaded 10 plugins. All four file scenarios went from 19 to 16 plugins before entering Insert mode. Redraw times for plain text and JSON changed little. The Markdown test used the actual project document. The other three files were generated samples.

- In an isolated terminal that gave no clipboard response, the first read went from about 10.29 seconds to 0.42 seconds. Subsequent local reads took less than 1 ms. A pseudoterminal also supplied valid OSC 52 responses for checks of Chinese text, linewise and characterwise copies, register isolation, and retries after timeouts.
- Three alternating groups of empty sessions waited about 1.1 seconds after startup, then measured CPU time for 4.5 seconds. Median CPU time per second fell from 9.49 to 6.40 ms. This short idle test cannot establish long-term memory growth.
- Checks covered word completion on first input in plain text, Markdown heading and list highlighting, clangd attachment after switching from a document to C++, and the GDB Variables window. GDB retained 8 entry breakpoints and the terminal received all 70 consecutive step commands.
- A trial of the bundled Markdown parser took about 637 ms for the first jump sequence with full highlighting active. The configuration retained the native Markdown syntax file. Other file types, search, and replacement keep the user's original regular expression engine.

## Repeat the measurements

Run the following commands from a project directory. You can substitute any text file for the file argument.

```bash
python3 ~/.config/nvim/scripts/tests/bench-nvim.py README.md --runs 5 --settle-ms 550
python3 ~/.config/nvim/scripts/tests/bench-nvim.py README.md --runs 3 --idle
```

The [benchmark script](../scripts/tests/bench-nvim.py) uses Linux `script` and `timeout` and isolates session state in a temporary directory. Its default delay of 1,900 ms allows time to observe the first language server diagnostic. With `--idle`, the script also measures CPU time for 5 seconds after empty startup. This window includes deferred startup work and differs from the earlier idle test that waited for the editor to settle.
