# Register and repair dormant low-level grep tests

Status: resolved in 0.3.18.

While qualifying the multiple-fixed-pattern change, explicitly importing
`src/search/grep.zig` into the library test root exposed 32 compilation errors
in existing tests that the normal test graph does not execute. Ordinary CLI
coverage still exercises the matcher, but these low-level tests are dormant.

Reproduce on the 0.3.16 source by adding `_ = search.grep;` to the test block in
`src/root.zig`, then running `zig build test` with the pinned Zig 0.17.0. Examples
include missing `try` before optional unwrapping, references to the removed
`MatchReport.match_text` field, and comparisons between report spans and VM
capture structs with incompatible field types.

Register the tests deliberately, update stale test API usage without changing
matching expectations merely to pass, and investigate any behavioral failures
that become visible. Check the other low-level search modules for the same test
registration gap. Run Debug and ReleaseFast qualification and record the added
test counts. Keep this follow-up separate from the literal performance fix.

The new literal automaton tests are explicitly registered in `src/root.zig`;
the new searcher integration tests use the existing app-test module boundary in
`src/main.zig`, so they run without pulling these stale tests into that fix.

## Resolution

The library test root now explicitly registers every public search module.
This adds 122 previously dormant tests, including 99 grep tests and adjacent
I/O, ignore, type, preprocessing, and scheduling tests. Stale test calls now
handle error unions and current report/capture structures.

After compilation, the enabled suite exposed 13 failures and three aborts.
Some expectations were stale: case-folded `a` followed by sensitive `A` does
match `AA`; an extra invalid byte cannot be ignored inside `x(ab)y`; Unicode
property classes exclude invalid bytes; newline-capable properties require
multiline mode. These corrections were checked against the current semantics
and ripgrep where applicable.

The remaining failures were in the legacy byte planner: UTF-8 repetition,
capture spans, empty alternatives, and zero-width repetition. The latter could
overflow its repetition counter. Those unproven plans now use the existing
general raw-byte VM. Proven literal and simple anchor plans remain eligible,
including the new literal-set optimization. No regex-provider change or
matcher rewrite was needed.

A native CLI regression also covers raw Unicode repetition, replacement
captures, repeated captures, and zero-width progress. Debug and ReleaseFast
checks each pass all 451 tests. Investigation and qualification logs are in
`local-state/grep-context-followups/`; the original qualified 0.3.17 executable
was preserved separately until the later 0.3.19 release was qualified and installed.
