# Matching context after max-count uses a context separator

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
