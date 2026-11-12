# Fix scaling of ordinary fixed-string line output

During the local-state inventory, installed zigrep 0.3.13 ReleaseFast spent more
than 154 seconds at one full CPU searching a roughly 928 MiB NDJSON file with
`-F '"category":"generated_review"'`. That command was stopped; jqz's NDJSON
filter and grouped query completed the analysis instead.

A bounded comparison reproduces strongly superlinear growth. It searches
prefixes of the same inventory for `"metadata":`, which occurs on every line.
Output goes to `/dev/null`; configuration is disabled. Each process has a
10-second deadline and GNU time records elapsed seconds.

| Input lines | zigrep | rg 15.2.0 |
| ---: | ---: | ---: |
| 1,000 | 0.19 s, exit 0 | 0.00 s, exit 0 |
| 4,000 | 2.91 s, exit 0 | 0.00 s, exit 0 |
| 8,000 | timed out after 10.00 s, exit 124 | 0.00 s, exit 0 |

These are local observations under concurrent load, not general performance
claims. Four times as many similarly sized lines took about fifteen times as
long; the larger bounded case timed out. The issue occurs in ordinary output,
without requesting line numbers or columns.

```sh
head -n 4000 INVENTORY.ndjson > sample.ndjson
/usr/bin/time -f '%e' timeout 10 zigrep --no-config -F '"metadata":' sample.ndjson > /dev/null
```

Required work:

- Investigate repeated prefix scans, line/column derivation, and match/report
  iteration. Establish the cause before choosing an optimization.
- Make this supported fixed-string workload scale approximately with input and
  output size, preserving match results and reporting semantics.
- Add portable native generated fixtures and relevant correctness regressions;
  do not commit the private local-state inventory. Keep timing thresholds out of
  ordinary unit tests and record bounded scaling measurements separately.
- Cover normal output, line/column prefixes, `-o`, context, and the existing
  empty-match regressions when their code is touched.
- Validate the default ReleaseFast configuration used by `~/bin/zigrep`; an
  optional prefilter alone should not hide a quadratic reporting path.
- Keep this as a separate reviewed fix from the literal-punctuation parser bug.
  Commit with the appropriate patch release, do not push, and report the
  qualified SHA before updating `~/bin`.

Parent task evidence is retained under
`/home/oleg/prog/z_llvm/local-state/retirements/retention-inventory-20261112/`.
The complete inventory is compressed there; native tests should synthesize
equivalent ordinary JSONL records rather than depend on that private path.

Completed in 0.3.15. Offset-aware matching removes repeated ASCII suffix
classification; a monotonic line cursor removes prefix rescanning; complete
case-sensitive literal plans search bytes directly. The default ReleaseFast
build completes the original full-inventory sparse query in 3.33 seconds with
44,304 expected records. See [validation results](../output-scaling-20261112.md).
