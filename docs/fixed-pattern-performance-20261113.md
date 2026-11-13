# Multiple fixed-pattern matching in 0.3.17

Pattern files and repeated `-e` options become escaped regex alternatives.
The search layer's existing literal shortcut accepted just one literal, so
multiple literals used the general VM. Long common path prefixes made each
byte expensive to process across the alternatives. The problem was matching,
independently of traversal and thread scheduling.

The search layer now recognizes alternatives made entirely of case-sensitive
literals and builds a sparse Aho-Corasick automaton. Common prefixes share trie
states, and failure links reuse suffixes after mismatches. A pending result is
returned only when no active prefix can produce an earlier start or a
higher-priority alternative at the same start. This preserves original pattern
order, overlapping literals, duplicate patterns, and empty alternatives.

The existing single-literal shortcut remains. Captures, anchors, classes,
repetition, case folding, and other operators retain their existing matching
paths. Pure literal regex alternatives benefit from the same optimization.
The regex provider and CLI pattern composition are unchanged.

## Qualification

Zig 0.17.0 passed `zig build check` and `zig build check --release=fast`, each
with 25/25 build steps and 328/328 tests. The final executable was built with
`zig build --release=fast`. These runs used task-owned local and global caches
under `local-state/fixed-pattern-performance/`, because the shared global cache
referenced a missing Zig build runner.

New native coverage includes:

- Exhaustive ordered triples from nine short literals, compared with an
  independent matcher across every short binary input and starting offset.
- Allocation-failure cleanup during automaton construction.
- Direct comparison with the general VM's ordered spans, and checks that
  unsupported operators retain their existing paths.
- Generated checksum manifests, shared prefixes, escaped punctuation, pattern
  files mixed with `-e`, overlapping and duplicate patterns, counts, inverted
  selection, context and max-count, replacement, JSON spans, empty alternatives,
  Unicode, invalid bytes, CRLF, multiline literals, and case-folding fallback.

The automaton tests are explicitly registered in the library test root. The
searcher comparisons use the app test module boundary. Enabling the older
low-level grep tests exposed a separate [test registration issue](plans/2026-11-13-dormant-grep-tests.md).

Twelve CLI cases agree with both 0.3.16 and ripgrep for line/column output,
only-matching output, counts, inverted selection, context, max-count,
replacement, quiet mode, path reports, JSON match events, and no-match status.
JSON comparison selects match events to exclude execution timings; the other
cases compare raw stdout, stderr, and exit status. Combining max-count with
matching after-context retains an existing [separator difference](plans/2026-11-13-max-count-context-prefix.md)
from ripgrep; old and new zigrep outputs agree.

## Measurements

The original private input is an 11,311,167-byte manifest with 41 path patterns.
The initial installed 0.3.16 measurement was **19.53 seconds**. A retained copy
of that binary took **33.79 seconds** in this qualification run under concurrent
compiler load. The ReleaseFast 0.3.17 candidate took **0.02 seconds**, as did
ripgrep 15.2.0. All three produced byte-identical stdout, empty stderr, and
exit status 0. Private paths and manifest contents are not committed as fixtures.

The [native corpus generator](../tools/fixed_pattern_corpus.zig) makes anonymous
checksum-like lines and patterns sharing a long prefix. Each command has a
15-second deadline and uses `--no-config -j1 -n -F -f PATTERNS MANIFEST`.
Times include ordinary output redirected to files.

| Input bytes | Patterns | 0.3.16 | 0.3.17 | ripgrep |
| ---: | ---: | ---: | ---: | ---: |
| 720,896 | 41 | 1.65 s | <0.01 s | <0.01 s |
| 2,883,584 | 41 | 6.63 s | 0.01 s | <0.01 s |
| 11,534,336 | 1 | 0.05 s | 0.05 s | <0.01 s |
| 11,534,336 | 8 | 4.27 s | 0.02 s | <0.01 s |
| 11,534,336 | 41 | timed out at 15 s | 0.03 s | 0.01 s |
| 11,534,336 | 128 | timed out at 15 s | 0.05 s | 0.03 s |

Every new output matches ripgrep byte for byte. Every completed old run also
matches. The timer reports hundredths of a second, and these are local
measurements rather than performance guarantees. Unit tests contain no timing
thresholds.

Generate the public workload with:

```sh
zig run tools/fixed_pattern_corpus.zig -- local-state/fixed-pattern-corpus
timeout 15 /usr/bin/time -f '%e %U %S %M %x' \
  zig-out/bin/zigrep --no-config -j1 -n -F \
  -f local-state/fixed-pattern-corpus/patterns-41.txt \
  local-state/fixed-pattern-corpus/manifest-65536.sha256 > /tmp/zigrep-fixed.out
```

Local logs retain exact commands, statuses, timings, output hashes, source
revision, and installed binary identity. Build caches and generated corpora can
be removed after installation verification; they are not required to reproduce
the public benchmark.
