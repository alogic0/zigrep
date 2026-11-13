# Multiple fixed-pattern searches are unexpectedly slow

Status: reproduced with installed zigrep 0.3.16, source `ca2ea35`.

Storage investigation uses a list of literal compiler paths to find their
references in checksum manifests. A single-threaded search of an 11,311,167-byte
manifest with 41 nonempty literal patterns takes 19.53 seconds (19.52 seconds
user CPU). The equivalent ripgrep search takes 0.01 seconds. Exit status and
complete output are identical. The patterns have long shared directory prefixes.

The wider search covers 897 checksum manifests totaling 176,995,187 bytes. File
discovery alone takes 5.83 seconds; the text search consumed roughly 90 seconds
and several CPU cores. The exact single-file measurement above isolates matching
from recursive discovery and thread scheduling.

## Local reproduction

The private workload remains in the sibling project; do not copy its contents
into committed tests:

```sh
cleanup_project=../z_llvm
patterns=$cleanup_project/local-state/storage-cleanup/remaining-investigation/canonical-compiler-paths.txt
manifest=$cleanup_project/local-state/validations/compiler-selection-completion-20261108/batch-30/accepted-artifacts.sha256
/usr/bin/time -f '%e %U %S %M %x' ~/bin/zigrep --no-config -j1 -n -F -f "$patterns" "$manifest" > /tmp/zigrep-fixed.out
/usr/bin/time -f '%e %U %S %M %x' rg --no-config -j1 -n -F -f "$patterns" "$manifest" > /tmp/rg-fixed.out
cmp /tmp/zigrep-fixed.out /tmp/rg-fixed.out
```

The original measurements and outputs are `/tmp/zllvm-zigrep-fixed.time`,
`/tmp/zllvm-rg-fixed.time`, `/tmp/zllvm-zigrep-fixed.out`, and
`/tmp/zllvm-rg-fixed.out`. Generate an anonymous corpus of checksum-like lines
and literal path patterns sharing prefixes for regression/benchmark coverage.

## Expected behavior and acceptance

- Diagnose why fixed-pattern lists do not use an efficient matching path and
  fix the owning search layer. Avoid changing filtering, output or exit semantics.
- Preserve overlapping/duplicate patterns, pattern ordering, empty patterns,
  counts, selected lines and relevant only-matching/JSON/replacement behavior.
  Unsupported fast-path combinations must retain their existing correct fallback.
- Add meaningful native regressions and bounded scaling measurements over input
  size and pattern count. Keep machine-specific timing limits out of unit tests.
- Run the repository's Debug and ReleaseFast qualification, compare output/exit
  behavior with a reference, and rerun the original workload using the fixed build.
- Follow the user's utility workflow: commit the fix and appropriate version
  update, then install a qualified ReleaseFast binary in `~/bin` once the parent
  cleanup task signals that its active collection has finished. Do not replace
  the installed search executable during that collection.

This work is authorized by the user's standing instruction to file and delegate
zigrep bugs found while using it for project cleanup. Scope is the zigrep repo;
the sibling project's payloads and cleanup sources must not be changed.
