# Output iteration fixes in 0.3.15

Repeated matching used the provider's one-shot API, which classified the entire
remaining haystack as ASCII on every call. Each emitted report also counted
newlines from the beginning of the file. Dense output therefore repeated both
suffix and prefix scans. Sparse literal matching additionally paid general VM
transition costs for every skipped byte.

Iteration now uses the provider's existing offset-aware API and retains the
original document context for anchors and boundaries. A constant-space line
cursor scans each line once, including when many matches share a long line.
An existing byte plan that proves a complete, case-sensitive literal with no
captures or anchors can search directly with `indexOfPos`. Other patterns keep
the general matcher. The optional SIMD prefilter remains disabled by default.

Native generated tests cover dense and sparse JSONL output, line/column
prefixes, only-matching output, context, many captures on one unterminated line,
Unicode, invalid input bytes, CRLF and scoped document anchors. Existing empty
and multiline match regressions also pass. The report module's tests are now
explicitly included in the library test root; its new cursor test checks every
byte boundary against the independent single-offset implementation.

`zig build check` and `zig build check --release=fast` each pass all 304 tests.
The ReleaseFast executable was built with `zig build --release=fast`.

The same retained inventory prefixes used to investigate the slowdown give
these local measurements under concurrent compiler load:

| Input lines | 0.3.13 | 0.3.15 |
| ---: | ---: | ---: |
| 1,000 | 0.19 s | 0.01 s |
| 4,000 | 2.91 s | 0.01 s |
| 8,000 | timed out at 10 s | 0.04 s |
| 16,000 | not measured | 0.06 s |
| 32,000 | not measured | 0.13 s |

Commands use `--no-config -F '"metadata":'`, write ordinary output to
`/dev/null`, and have a 15-second bound for the new measurements. Timing
thresholds are not part of unit tests.

The original sparse query, `-F '"category":"generated_review"'`, completes
against the full 928 MiB inventory in **3.33 seconds** and returns all **44,304**
expected records. The old attempt was stopped after more than 154 seconds.
The measurement includes reading gzip's decompressed stdin. This CLI still
buffers the input; peak resident memory was about 929 MiB. The line cursor's
constant space does not imply a streaming input implementation.

On the 32,000-line real inventory sample, stdout and exit status agree byte for
byte with ripgrep 15.2.0 for normal output, line/column prefixes, only-matching
output, sparse context and the punctuation-containing path extraction regex.
Private inventory data is not copied into this repository; generated native
fixtures provide the committed regression coverage. The local retirement report
retains the oracle output hashes, commands, source hashes and installed binary
identity. No network publication is part of this change.
