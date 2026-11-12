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

- [ ] Accept positional `-` as stdin for search commands, alone or alongside
  regular files. A literal file named `-` remains addressable as `./-`.
- [ ] Apply the normal matching, counting, filename, NUL, JSON, and exit-status
  policies to stdin. Preserve the documented `stdin` label unless there is a
  separately justified compatibility change; ripgrep calls it `<stdin>`.
- [ ] Document deterministic handling of mixed inputs and repeated `-` inputs.
  Consume the stream consistently without silently searching the same buffered
  content twice or hanging.
- [ ] Define and test interaction with `-f -`, which already consumes stdin as
  pattern data. Keep explicit file-only searches, `--files`, help, and version
  commands independent of unrelated stdin.
- [ ] Add native subprocess tests using a real pipe and redirected file input,
  including a mixed stdin/file search and an input with no matches.
- [ ] Update CLI help and the stdin section of `docs/supported-syntax.md`.

## Delivery

Fix the empty-match bug first, then add explicit stdin inputs. Follow existing
module boundaries and use native Zig tests. Run `zig build check` and the
targeted regressions, then verify an optimized source build with the minimal
reproductions and practical searches. Avoid unrelated refactors or a new
external runtime dependency.

Update the version through the repository's version tool when needed, record
test results here, and commit the completed changes. Do not push. Report the
resulting commits, version, checks, and any remaining limitations.
