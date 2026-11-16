# Avoid rescanning the prefix for each word boundary

Installed zigrep 0.3.23 times out after five seconds on a retained 69,988-byte
source file when searching `\bShape\b|shape ==|shape !=`. rg returns no matches
(exit 1) below the timing display's 0.01-second precision. The private workload
remains read-only in the caller's validation evidence; it is not a fixture.

A public synthetic reproducer is a file containing only N ASCII `x` bytes:

```sh
head -c 16384 /dev/zero | tr '\000' x > miss.txt
zigrep --no-config -n -e '\bShape\b|shape ==|shape !=' miss.txt
```

The installed executable takes 0.03, 0.13 and 0.51 seconds for 4,096, 8,192 and
16,384 bytes respectively, with identical empty output and exit 1. Doubling
input roughly quadruples CPU work. This is a scaling defect, not a proven
infinite loop. The initial caller /proc capture raced process completion and
its empty-pattern result is excluded; the confirmed source.* captures are used.

The shared VM's word-boundary and start-half-boundary helpers scan from byte 0
to the current position each time. Unanchored search invokes them at successive
positions, making this work quadratic. Fix that cause in zig-regex, preserve
Unicode/ASCII classification, invalid-byte behavior, byte offsets and capture
ownership, then adopt a qualified hash-pinned provider archive here.

Acceptance: native boundary/context and no-hit/late-hit regressions without
machine-specific timing assertions; growing synthetic timing comparisons;
provider Debug/ReleaseSafe checks and package caller; consumer Debug and
ReleaseFast checks; relevant output/status parity with rg; final ReleaseFast
atomic installation and exact retained-workload rerun. Keep utility evidence
in this repository and all z_llvm source, caches and integration state untouched.

## Qualified 0.3.24 result

The consumer adopts unmodified zig-regex 0.2.3 from provider commit
`9d9671fc497190b1097a3f7cc8937aa6bf8fc6f8`. Its archive is pinned by SHA-256 and
Zig package hash in the vendor receipt. Source and extracted archive each pass
120 provider tests, native example and actual Wasm execution in Debug and
ReleaseSafe; independent package callers pass 2/2 in each mode. No application
search-loop change is needed.

Consumer Debug and ReleaseFast full checks each pass 482/482 tests and 25/25
steps. A subsequent explicit legacy half-boundary assertion passes in both
modes, rerunning 65 CLI and seven development-tool tests with unchanged unit
results cached. Thirty-eight CLI cases match rg stdout, stderr and status,
covering growing misses, Unicode/ASCII/negative/half-boundaries, captures,
context and the exact retained workload. One additional raw half-boundary case
preserves existing zigrep output and agrees with rg on status.

ReleaseFast candidate measurements (seconds; small values are display-rounded):

| Input | 0.3.23 | 0.3.24 |
| --- | ---: | ---: |
| 16 KiB ASCII miss | 0.51 | <0.01 |
| 32 KiB ASCII miss | 2.10 | 0.01 |
| 64 KiB ASCII miss | 5-second timeout | 0.01 |
| 1 MiB ASCII miss | not run | 0.10 |
| 2 MiB ASCII miss | not run | 0.21 |
| 4 MiB ASCII miss | not run | 0.48 |
| Retained 69,988-byte workload | 5-second timeout | 0.01 |

The retained workload now returns empty stdout/stderr and exit 1, as rg does.
Timings are local observations, not performance guarantees or unit assertions.
The source pattern is loaded from the retained source.pattern.txt, avoiding the
invalid raced empty-pattern capture. Final build, installation and exact
installed-workload receipts remain in
`local-state/validations/word-boundary-scaling-20261116/`.

## Existing raw half-boundary difference

With `FF Shape FF` bytes without spaces between the byte and word,
`\b{start-half}Shape\b{end-half}` matches `Shape` in both installed 0.3.23 and
the fixed candidate; rg suppresses this half-boundary match beside malformed
UTF-8. The provider has always classified individual invalid bytes as nonword
units. This fix preserves that requested classification, and adds explicit CLI
coverage. Ordinary `\b`, ASCII-only and negative-boundary cases in the same
raw-byte fixture agree with rg. No new boundary-classification differences were
observed in the exhaustive/mixed native comparisons.
