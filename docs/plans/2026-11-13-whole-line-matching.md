# Whole-line matching for exact path checks

Status: implemented, qualified and installed in 0.3.21.

Installed zigrep 0.3.20 rejects `-x` with `UnknownFlag` and exit status 2.
The error status is correct; the missing capability is literal whole-line
matching (`-x` / `--line-regexp`), including composition with `-F` and `-q`.

The real workload checks `lsof -Fn` output for an exact executable path before
retiring a superseded helper. A prefix match would also match a different file
such as `helper.older`. Regex anchors are a workaround, but arbitrary literal
paths should not need regex escaping to be matched as complete lines.

```sh
printf 'n/tmp/example\nn/tmp/example.older\n' |
  zigrep --no-config -F -x 'n/tmp/example'
```

Expected: print only `n/tmp/example`, exit 0. Current: option error, exit 2.
With only `n/tmp/example.older` in the input, the exact query must exit 1.
Quiet mode must distinguish match (0), absence (1), and errors (2).

The first ad hoc caller incorrectly treated any nonzero result as absence.
The original pre-install lsof snapshot was subsequently verified with a Bash
literal whole-line comparison and contained no matching open paths. Callers
must handle errors separately regardless of whether this feature is available.
This gap did not affect z_llvm's native cleanup: its file-discovery adapter
rejects zigrep's error exit status.

Acceptance:

- Add `-x` and `--line-regexp` and document their CLI/library behavior.
- Qualify regex and fixed strings, multiple `-e` / `-f` patterns, empty patterns
  and lines, CRLF, missing trailing newline, inversion, counts, quiet output,
  context and `--max-count`, stdin and named files. Compare supported semantics
  and exit statuses with ripgrep; keep any unsupported combinations explicit.
- Add native regression tests and verify Debug and ReleaseFast/check targets.
- Bump and commit the qualified release, install its ReleaseFast binary in
  `~/bin`, then rerun the reproducer and the real exact-path check.
- Retire only this task's private caches/fixtures after qualification, retaining
  concise results and hashes. Preserve existing `local-state` and unrelated work.

The original local workload is retained, outside Git, at
`../z_llvm/local-state/storage-cleanup/generated-review/helper-open-files.txt`.
Its three checked paths are the operational `clean-storage` helper and the
`clean-storage` / `clean-storage.qualified` files under `generated-review/`.
Do not commit this machine-specific lsof listing or change z_llvm artifacts.

## Implementation and qualification

The CLI accepts short, combined and long forms of the flag and forwards it to
the library's `SearchOptions.line_regexp` in stdin, sequential and parallel
searches. After parsing, line-start and line-end nodes constrain the complete
expression. This preserves capture numbering, isolates the outer boundaries
from local flags, and lets a shorter alternative fail its end boundary before
trying a longer alternative. Fixed patterns are escaped before this step.

Debug and ReleaseFast `zig build check` each pass all 469 tests, including two
new library tests and five subprocess tests. Coverage includes malformed
patterns and missing inputs returning 2, plus repeated patterns, captures,
empty patterns/input, CRLF, an unterminated final line, Unicode case folding,
inversion, counts, context, max-count and parallel named-file execution.

The qualified ReleaseFast binary also passes 33 comparisons with ripgrep
15.2.0: stdout and exit status agree, including `-x 'foo|foobar'` and
`-Fx -e foo -e foobar` on `foobar`. The buffered-read comparison uses ripgrep's
equivalent `--no-mmap` flag. Explicit CR matching is compared through counts
because zigrep's established text output escapes control bytes. Multiline
matching is compared without line numbers because zigrep uses one prefix per
display block; existing unsupported option combinations remain unchanged.

The original lsof listing contains 1,197,312 bytes. All three exact queries
return 1, agreeing with ripgrep and independent Bash whole-line equality:
zero matching open paths. No listing contents are included in Git.

Local build commands use only this task's private caches:

```sh
export ZIG_GLOBAL_CACHE_DIR="$PWD/local-state/whole-line-20261113/global-cache"
zig build check --cache-dir local-state/whole-line-20261113/local-cache --summary all
zig build check --release=fast --cache-dir local-state/whole-line-20261113/local-cache --summary all
zig build --release=fast --cache-dir local-state/whole-line-20261113/local-cache --summary all
```

Build logs, the parity harness/results and original-workload checks are retained
under `local-state/whole-line-20261113/`. These local records are outside Git.

## Installation and retirement

The ReleaseFast binary built from implementation commit
`3a7e6e32c168133658e49df12b045246cff9a94f` was installed atomically as
`~/bin/zigrep`, with mode 0755. The installed executable reports `zigrep 0.3.21`
and has SHA-256
`a18f3b49cd8744fa348575b316d5989b70b887aec34b98ea28a3cd86b30883b8`.
Its bytes match `zig-out/bin/zigrep`.

All 33 parity cases were repeated through the installed path. The original
synthetic example now prints only `n/tmp/example`, returns 0, and returns 1
when only the suffixed path exists. The installed original-workload rerun
again returns 1 for all three queried paths, with zero exact Bash matches.

After qualification, the task's private local/global caches, generated parity
fixtures, synthetic input and copied 0.3.20 executable were retired. Hashed
`zig-file-audit` inventories verified the retained state and found no file
hardlinks in the task directory. Allocated bytes fell from 734,019,584 to 73,728:
**733,945,856 allocated bytes reclaimed**. Existing local state, source,
the installed/build binary and concise qualification evidence were preserved.
The accounting record is
`local-state/whole-line-retirement-20261113/record.json` (outside Git).
