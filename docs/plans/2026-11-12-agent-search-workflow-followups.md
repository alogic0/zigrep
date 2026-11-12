# Fix empty-match output and support explicit stdin paths

Use `zigrep` as the normal search tool for the agent's repository and cleanup
work. Two issues remain in the tested command surface: extra empty matches in
`--only-matching` output, and no support for `-` as an explicit stdin input.

## Baseline and validation

Tested on Linux with Zig 0.17.0:

- Source: `ebee404a5830105334a05f4e551bd0c128e2af78`.
- Binary: `zig-out/bin/zigrep`, version 0.3.12.
- Binary SHA-256: `817a088643e4f26014a537078b1bb05a3712d879bf44f0c90bc82eab63bdefca`.
- Reference: ripgrep 15.2.0 (`e89fff89ac`). Use it only as a comparison tool.
- `zig build test test-cli --summary all` passes: 17/17 build steps, 22/22
  subprocess tests; the two other test runners reused their cached successes.
- 36/39 additional comparisons passed. They cover file listings, globs, ignore
  rules, hidden files, symlinks, NUL separators, literal and regex searches,
  anchors, classes, line numbers and columns, counts, inversion, context,
  pattern files, replacement, headings, parallel search, piped stdin, and real
  searches in `src`, `tools`, and `docs`. Three failures reduce to the two
  requests below.

The `zigrep` currently on PATH is an older standalone 0.3.11 binary. All findings
here use the source build by absolute path. Updating global shell configuration
is outside this request.

## Bug: only-matching prints extra empty matches and a nonexistent line

Run from the repository root:

```sh
printf 'a\n' | ./zig-out/bin/zigrep --no-config -no 'a*'
```

Actual output, with exit status 0:

```text
1:a
1:
2:
```

Expected output, also produced by `rg --no-config -no 'a*'`:

```text
1:a
```

The input has only one line. `a?` reproduces the same problem. With
`-no --column`, the extra records are `1:2:` and `2:1:`. A larger ordinary source
fixture also produces extra empty records after nonempty matches. Normal `-n`
and `-c` output already behave correctly for the minimal input and must stay
correct.

Required behavior:

- [x] Preserve the expected nonoverlapping match iteration when a pattern can
  match empty text, including an empty match immediately after a nonempty match.
- [x] Do not invent a trailing line after a final newline in ordinary
  line-oriented output.
- [x] Add native regressions for `a*`, `a?`, an empty pattern, anchors, inputs
  with and without a final newline, and empty input. Cover `-o`, line/column
  prefixes, and replacement where the same iteration is used.
- [x] Keep Unicode advancement and explicit multiline behavior correct; do not
  fix this by discarding every zero-width match. Compare the supported cases
  with ripgrep, and preserve documented raw-byte display behavior.

Investigate the consumer's match iteration and reporting before changing the
pinned regex dependency. A dependency change, if actually necessary, must
follow the existing provenance and ownership rules.

## Feature: allow `-` as an explicit stdin search input

Run from the repository root:

```sh
printf 'alpha\n' | ./zig-out/bin/zigrep --no-config -n alpha -
```

Actual behavior: no stdout, exit status 2, and this diagnostic:

```text
warning: skipping -: file not found
```

Expected: search stdin, print `1:alpha`, and return 0. The command works today
only if the final `-` is omitted. Explicit stdin is useful for reusable command
builders and for searches that combine piped input with named files.

Required behavior:

- [x] Accept positional `-` as stdin for search commands, alone or alongside
  regular files. A literal file named `-` remains addressable as `./-`.
- [x] Apply the normal matching, counting, filename, NUL, JSON, and exit-status
  policies to stdin. Preserve the documented `stdin` label unless there is a
  separately justified compatibility change; ripgrep calls it `<stdin>`.
- [x] Document deterministic handling of mixed inputs and repeated `-` inputs.
  Consume the stream consistently without silently searching the same buffered
  content twice or hanging.
- [x] Define and test interaction with `-f -`, which already consumes stdin as
  pattern data. Keep explicit file-only searches, `--files`, help, and version
  commands independent of unrelated stdin.
- [x] Add native subprocess tests using a real pipe and redirected file input,
  including a mixed stdin/file search and an input with no matches.
- [x] Update CLI help and the stdin section of `docs/supported-syntax.md`.

## Delivery

Fix the empty-match bug first, then add explicit stdin inputs. Follow existing
module boundaries and use native Zig tests. Run `zig build check` and the
targeted regressions, then verify an optimized source build with the minimal
reproductions and practical searches. Avoid unrelated refactors or a new
external runtime dependency.

Update the version through the repository's version tool when needed, record
test results here, and commit the completed changes. Do not push. Report the
resulting commits, version, checks, and any remaining limitations.

## Completed implementation and verification

The empty-match fix was committed first as `7fcbc32`. Match and capture iteration
now share nonoverlap handling, suppress a virtual trailing line in ordinary
line mode, and retain scalar-safe advancement. A regression also fixes counting
the last unterminated line twice when its pattern can match empty text.

Explicit stdin is integrated into the existing path coordinator. Input is
buffered once, the first `-` is searched in operand order, and later `-`
operands are skipped. `-f -` consumes that buffer as patterns, leaving EOF for a
positional `-`. Mixed JSON output ends with one aggregate summary. File-only
commands, `--files`, help, and version still finish without waiting for stdin.
The release is **0.3.13**, updated through `zig build version -- set 0.3.13`.
The pinned regex dependency and tool-provider snapshots are unchanged.

Validation on Linux with Zig 0.17.0:

- `zig build check`: 284 tests passed, including 30 native subprocess tests.
- ReleaseSafe with `-Dsimd_prefilter=true`: 277 selected tests passed; all four
  benchmark smoke cases passed.
- The two standalone reproductions now print only `1:a` and `1:alpha`,
  respectively, and return 0 from the optimized source build.
- 168 comparisons covering empty-capable ASCII patterns, line and column
  prefixes, replacement, blank lines, and empty input match ripgrep exactly.
  Evidence: `/tmp/zigrep-followup-empty-oracle.json`.
- The original workflow suite passes 38/39 comparisons exactly. The mixed
  stdin/file case differs only in label and output order: `stdin` and operand
  order are intentional. All 39 agree after normalizing those two policies.
  Evidence: `/tmp/zigrep-workflow-followup.iX9Hvu/report.txt` and `results/`.

Remaining boundaries: text and path output keep `stdin`; JSON retains the
pre-existing `<stdin>` label, correcting the older documentation. Stdin is
buffered to EOF and retains the existing path-only `--null` and no-`--pre`
restrictions. Unicode zero-width advancement stays scalar-based; end-of-input
zero-width matches on unterminated lines and explicit multiline boundaries
remain visible. Some of these edge cases differ from ripgrep 15.2.0 and are
covered by native tests rather than copied from its byte-oriented output.
The global PATH binary and shell configuration were not changed.
