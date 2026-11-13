# Matching context after max-count uses a context separator

Status: resolved in 0.3.19.

This preexisting difference was found while comparing the 0.3.16 and 0.3.17
literal-search outputs with ripgrep 15.2.0. With three matching lines:

```sh
printf 'hit one\nhit two\nhit three\n' | zigrep --no-config -n -m2 -A1 hit
printf 'hit one\nhit two\nhit three\n' | rg --no-config -n -m2 -A1 hit
```

Both tools select the same three lines and exit 0 without stderr. Zigrep
prints the third line as `3-hit three`; ripgrep prints `3:hit three`. The extra
line is included as after-context once the selection limit is reached, but it
still matches the pattern and ripgrep retains the matching-line separator.

Check the intended max-count/context reporting contract, fix the reporting
owner, and cover matching and nonmatching after-context, line/column prefixes,
before-context, and overlapping context groups. Preserve the selected-line
limit and run Debug and ReleaseFast checks plus reference comparisons. Keep
this reporting follow-up separate from the literal-search performance change,
which preserves the prior zigrep output.

## Resolution

The context collectors now distinguish selected lines from matches within the
final after-context window. Those additional matches retain match separators,
byte columns, replacement captures, and reported match statistics, while only
selected lines establish the context windows. A match after the selection limit
therefore cannot extend output into another context group.

Both ordinary and replacement output use the same selection-limit policy.
Native regressions cover matching and nonmatching after-context, filename and
column prefixes, before-context, disjoint and overlapping windows, all captures
on each replacement line, and statistics. Debug and ReleaseFast checks each
pass all 454 tests. Twelve direct reference comparisons cover these modes;
statistics comparisons select the match and matched-line counters because
ripgrep and zigrep use different streams for timing diagnostics. The
original 41-pattern manifest still produces identical output in 0.02 seconds.

Qualification and installation records are retained under
`local-state/grep-context-followups/`. After the parent collector finished,
0.3.19 was installed atomically and the installed original workload passed in
0.02 seconds with byte-identical stdout, empty stderr, and exit status 0.
The installed SHA-256 is
`200d27a0047076a7fe060a39b3d73ac4aa06a510357ca12fefad8c02cc40fe91`.

Completed task-owned caches, generated corpora, obsolete binary snapshots, and
input fixtures were retired after verified before/after inventories, reclaiming
1,804,275,712 allocated bytes. Source, evidence, the installed/build binaries,
and preexisting local state were retained. The exact retirement record is
`local-state/utility-retirement-20261113/record.json`.
