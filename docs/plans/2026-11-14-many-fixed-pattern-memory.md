# Excessive compilation memory for many fixed patterns

Status: reproduced; implementation in progress. Installation waits for the
storage-cleanup owner to release the installed binary.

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
