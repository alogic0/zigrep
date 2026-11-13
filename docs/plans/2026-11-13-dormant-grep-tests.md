# Register and repair dormant low-level grep tests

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
