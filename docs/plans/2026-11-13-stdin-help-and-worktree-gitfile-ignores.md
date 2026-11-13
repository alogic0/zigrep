# Stdin Help Clarity and Git Worktree `.git`-File Ignore Resolution (2026-11-13)

Status: planned

This plan covers two targeted improvements to `zigrep` discovered while working
across multi-worktree Git repositories (`git worktree add ../repo-task ...`) and
shell pipelines.

## 1. Clarify Automatic Piped-Stdin Behavior in `--help` and Docs

### Current vs Expected

`zigrep` already detects piped/redirected non-TTY stdin when `PATH` is omitted
(while searching `"."` when stdin is a terminal or `/dev/null`), matching `rg`
ergonomics:

```sh
printf 'alpha\nbeta\n' | zigrep --no-config 'alpha'
# prints: alpha (exit 0)
```

However, `zigrep --help` currently states only:

```text
search recursively for PATTERN starting at each PATH, or "." when omitted
use PATH "-" to search stdin once; use "./-" for a file named "-"
```

This misleads users and automation agents into thinking `zigrep` always searches
`"."` when `PATH` is omitted even on a pipe.

### Requirements

- Update `--help` and `README.md` so the default `PATH` behavior accurately and
  concisely documents piped/redirected stdin auto-detection vs `"."` fallback
  (and when explicit `"-"` is still useful, e.g. to force stdin when `/dev/null`
  is attached or alongside other arguments).
- Ensure subprocess tests explicitly cover omitted-`PATH` piped stdin vs
  `/dev/null` stdin vs explicit `"-"`.

## 2. Git Worktree `.git` Pointer-File Ignore & Exclude Resolution

### Current vs Expected

In `git worktree` checkouts, `.git` at the worktree root is a **regular file**
rather than a directory:

```text
gitdir: /path/to/main-repo/.git/worktrees/feature-worktree
```

Inside that `gitdir`, an optional `commondir` file (commonly `../..`) points to
the shared `.git` directory containing `info/exclude`. Furthermore, `.git` being
a file (not a directory) affects repository-root boundary detection (stopping
parent `.gitignore` traversal at the worktree root unless `--no-ignore-parent` /
VCS boundary rules say otherwise, and reading `info/exclude` from the resolved
`commondir`/`gitdir`).

### Requirements

- Inspect how `zigrep` currently detects `.git` boundaries and loads
  `.git/info/exclude` during directory traversal.
- Support `.git` pointer files (`gitdir: <path>`, both relative to the worktree
  root and absolute paths, plus `commondir` resolution inside that `gitdir` per
  Git's worktree layout):
  - Treat a directory containing a `.git` file as a Git repository root boundary
    just like a directory containing a `.git/` directory.
  - Load `info/exclude` from the resolved common Git directory (or `gitdir` when
    `commondir` is absent) when VCS ignore rules are active.
  - Handle malformed, missing, or oversized `.git` / `commondir` files safely
    without failing the search or escaping into unbounded reads.
- Compare worktree ignore behavior and exit codes directly against `rg` on a
  disposable synthetic main-repo + worktree fixture (outside Git or in a temp
  test dir; never commit private data).

## Acceptance & Qualification

- Use `/home/oleg/bin/zig` (`0.17.0` per `.zigversion`) and private task caches
  under `local-state/worktree-stdin-20261113/` (following recent plans such as
  `docs/plans/2026-11-13-whole-line-matching.md`), preserving existing
  `local-state/` records.
- Bump the patch/minor version appropriately (`versions.zon` / build version
  tooling used by `zigrep`), format Zig code, run `git diff --check`, and verify
  both Debug and `ReleaseFast`:
  - `zig build check`
  - `zig build check --release=fast`
  - `zig build --release=fast`
- Commit verified slices using `git commit -F <tempfile>` and plain `rm <tempfile>`.
- Atomically install the qualified `ReleaseFast` binary to `/home/oleg/bin/zigrep`
  (mode `0755` via a temp file in `/home/oleg/bin`, byte-verified against the
  `ReleaseFast` output), verify `/home/oleg/bin/zigrep --version` and SHA-256,
  rerun ripgrep parity checks through `/home/oleg/bin/zigrep`, retire only this
  task's temporary build caches/fixtures, and record final commit SHA, version,
  and SHA-256 in this plan document.
