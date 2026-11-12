# ripgrep session compatibility

The source is Codex session `01a1c2b0-45c7-7560-9ad0-050e8f6970f8`, found in
`~/.codex-llc/sessions/2026/11/09/rollout-2026-11-09T17-41-34-01a1c2b0-45c7-7560-9ad0-050e8f6970f8.jsonl`.
Its working directory was `~/prog/z_llvm`.

The analysis extracted shell command strings from recorded `exec` tool calls,
then tokenized their individual `rg` stages. It found **400 invocations in 328
command blocks**. Commands were inspected as data; surrounding build, cleanup,
and other shell operations were not replayed.

| Observed use | Invocation count |
| --- | ---: |
| File listing with `--files` | 81 |
| A search receiving input from another pipeline stage | 110 |
| Options following positional arguments | 67 |
| Attached context counts (`-A42`, `-A16`, `-A38`, `-A65`) | 4 |
| Literal patterns loaded with `-F -f` | 4 |

The option inventory also includes `-n`, `-i`, `-uuu`, `--hidden`, `--no-ignore`,
`-g`, `--glob`, `-c`, `-v`, `-F`, `-l`, `-o`, `-m`, `--max-count`, `-A`, `-B`,
and `-C`. Patterns include anchored Zig declarations, alternations, escaped
literals, and a path extraction expression containing `[^"[:space:]]`.

## Changes

- Parse flags after patterns and paths, attached short-option values, short
  option clusters, and long options with `=`. Preserve `--` as the terminator.
- Read repeated `-f`/`--file` sources, combine them with `-e`, escape each line
  under `-F`, and distinguish an empty pattern file from a blank pattern.
- Make `--files -uuu` valid, omit `./` for implicit-root listings, and avoid
  waiting for unrelated stdin during file listing or explicit-path searches.
- Apply anchors to every input line and preserve boundary context when finding
  successive matches.
- Match glob basenames and invocation-relative paths correctly, distinguish `*`
  from `**`, honor ordered exclusions, and prune excluded directories.
- Stream unsorted file listings, return `1` for an empty listing, preserve valid
  results alongside missing-path diagnostics, and exit quietly on broken pipes.
- Expand POSIX ASCII classes in the consumer without changing the pinned regex
  dependency. Keep negated classes inside a single line unless `-U` is enabled,
  preventing invalid match spans in `-o` output.

## Validation

The full invocation inventory is compared with the installed `rg 15.2.0` using
temporary bounded fixtures. The replay preserves option order, counts, and
search patterns, and substitutes fixture paths and pattern-file contents for
historical inputs. It compares exit status, output lines, and whether stderr is
present. Directory output order is normalized because neither tool promises an
order without a sort flag. Native tests separately assert exact context and
match output.

On 2026-11-12, **400/400 fixture replays matched**. An additional **112/112
searches against surviving original files matched** using ReleaseSafe with the
SIMD prefilter enabled. That pass selected explicit existing regular-file
inputs no larger than 256 KiB each, without shell wildcard expansion or live
pipeline producers, and used a five-second subprocess deadline.

`zig build check` passed all 276 tests. `zig build test test-cli bench-smoke
-Doptimize=ReleaseSafe -Dsimd_prefilter=true` passed all 269 selected tests and
the four benchmark smoke cases. Debug builds can exceed the short replay
deadline on larger regex searches; use an optimized build for those workloads.

The permanent regressions are in `tools/rg_compat_tests.zig` and run through
`zig build test-cli` and `zig build check`. They cover parsing, pattern files,
stdin lifetime, anchors, globs, ignore precedence, directory pruning, missing
paths, closed pipes, and POSIX classes.

This is compatibility with the observed command surface, not a claim of full
ripgrep equivalence. Historical temporary files and processes cannot be
reconstructed. The existing limits in `supported-syntax.md`, including the
smaller ignore-rule implementation, still apply.
