# Whole-line matching for exact path checks

Status: requested from the z_llvm storage review.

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
