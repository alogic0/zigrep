# Excessive compilation memory for many fixed patterns

Status: fixed, qualified and installed in 0.3.23.

The storage audit invoked installed zigrep 0.3.22 from the sibling z_llvm
checkout with 69,267 literal paths (9,487,723 bytes):

```sh
zigrep --no-config -l -F \
  -f local-state/storage-cleanup/resolve-all-20261114/all-products/compiled-paths.txt \
  src tools build.zig docs
```

The caller observed more than 11 GiB RSS and about 468% CPU after approximately
36 seconds, then stopped that search. A separate bounded path-token scan was
used to complete the audit. This report does not treat that different query
as an equivalent benchmark.

Bounded reproduction against a 34-byte non-matching input, one worker, with
a 768 MiB virtual-memory limit and 15-second timeout:

| Literal patterns | Peak RSS (KiB) | Elapsed (s) | Exit |
| ---: | ---: | ---: | ---: |
| 128 | 3,600 | 0.00 | 1 |
| 512 | 8,932 | 0.01 | 1 |
| 2,048 | 29,316 | 0.04 | 1 |
| 8,192 | 118,588 | 0.31 | 1 |
| 16,384 | 246,056 | 0.82 | 1 |
| 69,267 | 743,000 | 5.75 | 2, OutOfMemory |

The existing literal fast matcher is constructed only after expanding all
patterns into regex parser/HIR/NFA and byte-plan representations. Parallel
workers each compile the same pattern independently; this machine defaults
to 16 workers. The problem is compilation memory and duplicated construction,
even when the input being searched is tiny.

Acceptance:

- Construct case-sensitive fixed-pattern matchers directly from their literal
  inputs, avoiding per-character regex representations.
- Share immutable compiled matcher data across parallel workers.
- Preserve ordered alternatives, duplicates, empty sources/patterns, raw
  haystack bytes, Unicode folding, whole-line and multiline behavior, capture
  replacement rules, context/count/quiet modes and stdin/file pattern sources.
- Add bounded native regression tests and qualify Debug and ReleaseFast checks.
- Compare scaling and original-workload output/status with ripgrep under
  explicit resource limits; retain concise evidence outside Git.
- Commit a versioned, qualified candidate. Coordinate installation separately;
  do not change the binary used by active cleanup operations.
- Retire only this task's completed temporary caches and fixtures according to
  the shared utility workflow; preserve preexisting local state.

The original pattern list remains outside Git at
`../z_llvm/local-state/storage-cleanup/resolve-all-20261114/all-products/compiled-paths.txt`.
Do not commit its private contents or modify z_llvm artifacts.

## Implementation

Fixed strings remain literal slices through pattern-file resolution. The
searcher constructs the existing sparse literal trie directly, without first
building regex parser/HIR/NFA or byte-plan copies. `Searcher.initLiteralPatterns`
exposes this path to library users; single-pattern `.fixed_strings = true`
uses it too. Whole-line matching checks complete trie prefixes and preserves
the order of alternatives, including multiline alternatives when enabled.

Case-folded searches keep the Unicode regex implementation. Their large-pattern
compilation can still be costly; this qualification measures case-sensitive
fixed strings. Parallel workers now share one immutable compiled matcher per
entry batch for both literal and regex searches, using the thread-safe allocator
for each match's temporary state.

## Qualification

All 480 tests pass in Debug and ReleaseFast, including a deterministic test
compiling 4,096 long shared-prefix literals within a 2 MiB fixed-buffer
allocation budget. Native process coverage checks 4,096-pattern file selection
with one and four workers and rejects suffixed paths under `-Fx`. Existing
tests cover duplicates, ordered overlaps, replacements, empty patterns, raw
haystack bytes, Unicode folding, stdin, context/count modes and multiline data.

The ReleaseFast candidate passes 39 stdout/exit comparisons with ripgrep 15.2.0,
including both smart-case directions and pattern input from stdin. Default
control-byte escaping and multiline line-prefix conventions remain unchanged;
comparison cases use counts or unprefixed output where those formats differ.

The bounded single-worker, tiny-input measurements now show:

| Literal patterns | Peak RSS (KiB) | Elapsed (s) | Exit |
| ---: | ---: | ---: | ---: |
| 128 | 1,988 | 0.00 | 1 |
| 512 | 2,576 | 0.00 | 1 |
| 2,048 | 4,192 | 0.00 | 1 |
| 8,192 | 11,328 | 0.01 | 1 |
| 16,384 | 28,920 | 0.03 | 1 |
| 69,267 | 106,612 | 0.11 | 1 |

The original query, with its default worker count and all four source roots,
completes in 0.53 s at 119,740 KiB peak RSS. Ripgrep completes in 0.53 s at
99,724 KiB. Both return 0 and select the same 54 files after sorting their
path-only output. These two read-only comparisons ran concurrently under
individual 768 MiB virtual-memory and 20-second limits. A one-worker candidate
run also selects the same files, in 0.78 s at 111,884 KiB. These are local
measurements, not timing thresholds in the test suite.

The original pattern file's SHA-256 is unchanged:
`24f403c476184945eb966b9249212d57fb4d67d03b23ed8b0c858c74c6ad2c12`.
No z_llvm files or installed binaries were modified.

Build commands use only task-owned caches:

```sh
export ZIG_GLOBAL_CACHE_DIR="$PWD/local-state/many-fixed-20261114/global-cache"
zig build check --cache-dir local-state/many-fixed-20261114/local-cache --summary all
zig build check --release=fast --cache-dir local-state/many-fixed-20261114/local-cache --summary all
zig build --release=fast --cache-dir local-state/many-fixed-20261114/local-cache --summary all
```

The qualified executable was preserved separately as
`local-state/many-fixed-20261114/zigrep-0.3.23`, SHA-256
`8602103292a9f1c9a7146716b5650b509a3f9c6bfbea171aa406d298f824dbb4`.
Until installation was authorized, the installed executable remained 0.3.22, SHA-256
`a3407754da81fc6ae7302c060966d787741141c35b2350c794ff6a28654e6992`.
Build logs, comparisons, hashes and workload outputs are retained outside Git.
Installation and its original-workload rerun were completed after explicit
coordination with the cleanup owner, as recorded below.

Implementation commit: `23b77c1bbd618b700ed7ba8dd4056fe786d39765`.

## Completed temporary-state retirement

The task's private global/local build caches and generated fixtures were
retired after qualification. Hashed `zig-file-audit` inventories verified both
states and found no file hardlinks in the task root. Allocated bytes fell from
487,837,696 to 13,758,464: **474,079,232 allocated bytes reclaimed**.

This first retirement retained the baseline 0.3.22 and qualified 0.3.23
executables for installation coordination, source and qualification records.
Preexisting local state and the installed binary remained unchanged. The local
accounting record is `local-state/many-fixed-retirement-20261114/record.json`.

## Installation and final retirement

After the main collector became idle, the qualified ReleaseFast candidate was
installed atomically into `~/bin/zigrep` with mode 0755. Installation and the
original-workload verification held an exclusive `flock` on the existing
`../z_llvm/local-state/storage-cleanup/cleanup.lock`; the lock was released
after verification. No z_llvm source, evidence or payload files were changed.

The installed executable reports `zigrep 0.3.23`, matches the build bytes, and
has SHA-256
`8602103292a9f1c9a7146716b5650b509a3f9c6bfbea171aa406d298f824dbb4`.
Its original 69,267-pattern query completes in 0.49 s at 119,072 KiB peak RSS,
returns 0, and selects the same 54 files as a fresh ripgrep run (0.46 s,
104,928 KiB). Sorted output also matches the pre-install qualification result;
the original pattern list's hash is unchanged. Both reruns used the existing
768 MiB virtual-memory and 20-second limits.

The copied baseline and candidate executables were then retired, preserving
the installed/build executable and qualification evidence. Verified hashed
inventories show another **13,611,008 allocated bytes reclaimed**, from
13,758,464 to 147,456 allocated bytes in the task root. Total task reclamation
is **487,690,240 allocated bytes**. Preexisting local state remains intact.

The installation, lock, workload and final retirement receipts are retained in
`local-state/many-fixed-installation-20261114/record.json` and adjacent logs,
outside Git. The earlier qualification and retirement receipts remain as
historical records of the installation hold.
