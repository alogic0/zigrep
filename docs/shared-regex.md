# Shared regex adoption — 0.3.12

The parser, HIR, NFA, VM, DFA and Unicode tables now come from the pinned
`zig-regex` 0.2.0 source package. The CLI retains file traversal, line iteration,
byte-search planning, case-mode selection, replacement and output policy.
`zigrep.regex` re-exports the dependency for existing embedding callers.

The initial shared-core adoption kept the CLI on Zig 0.15.2. The CLI now
requires Zig 0.17.0 and uses its explicit `std.Io` filesystem, process and
concurrency APIs. The pinned pure core was already qualified on both compiler
versions. Build profiles apply to both the library and CLI modules. The existing `simd_prefilter`
build option is forwarded as a per-compilation library option.

The shared core includes subsequent matching and allocation-ownership fixes.
CLI acceptance compares stdout, stderr and exit status against the old binary,
with only JSON `elapsed` and `elapsed_total` fields excluded. Of 27 process
cases, 22 agree and five intentionally change:

| Pattern / operation | Input | Old result | Shared core result |
| --- | --- | --- | --- |
| `-o a+` | `aaa` | three `a` matches | one `aaa` match |
| `-o (a+)` | `aaa` | three `a` matches | one `aaa` match |
| `-o \p{Greek}+` | `Σσ σ` | `Σ`, `σ`, `σ` | `Σσ`, `σ` |
| `--text -o bad:.+` | `bad:` + `FF` + `needle` + `FE` bytes | `bad:\xFF` | `bad:\xFFneedle\xFE` |
| `--replace X a+` | `aaa` | `XXX` | `X` |

These are corrections to greedy priority already present in the shared core;
the old engine stopped at the first accepting prefix. The CLI regression in
`src/cli_integration_tests.zig` covers all five and verifies that lazy `a+?`
still produces individual matches. Statuses and diagnostics do not change.

Checks cover Debug and ReleaseSafe, with the SIMD option both off and on. The
CLI's tests no longer count dependency-internal tests: those run separately in
the provider on both qualified compilers. The benchmark smoke remains a smoke
check, not evidence of a performance gain.
An actual test/install build also passes with empty local and global caches;
direct `zig fetch` uses an archive path, while the manifest retains a relative
`file:` URL. The final provider archive corrects those installation instructions.

The comparison also records existing misses for `^[a-z]+$` against a line inside
a multi-line file, `^two$` on CRLF input and `^$` on an empty line. Those misses
occur in both binaries and remain separate CLI line-admission/anchor work; this
adoption does not claim to repair all search semantics.

## Word-boundary scaling in 0.3.24

The current pin is zig-regex 0.2.3, provider revision
`9d9671fc497190b1097a3f7cc8937aa6bf8fc6f8`. Its VM reads bounded local UTF-8
context for word and start-half-boundary assertions instead of rescanning each
prefix. Exhaustive short-byte and mixed malformed/valid UTF-8 comparisons
preserve prior classification, byte offsets and captures.

Provider source and extracted archive each pass 120 tests, native example and
actual Wasm execution in Debug and ReleaseSafe. Independent pinned-archive
callers pass 2/2 tests in each mode. The CLI additionally covers growing misses,
late matching lines, captures and malformed-byte boundaries in its own native
suite. Archive identity is recorded in [vendor/README.md](../vendor/README.md);
consumer timing and installed-workload receipts belong to the
[scaling investigation](plans/2026-11-16-word-boundary-scaling.md).
