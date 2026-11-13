# Stdin Help Clarity and Git Worktree `.git`-File Ignore Resolution (2026-11-13)

Status: implemented, qualified and installed in 0.3.22.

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

## Implementation and qualification

- **Implicit stdin clarity and `/dev/null` fallback (`663ea9d`)**: `--help`,
  `README.md`, and `docs/supported-syntax.md` now document that omitted `PATH`
  reads piped or redirected stdin and falls back to `"."` when stdin is a
  terminal or `/dev/null`, while explicit `"-"` forces reading stdin and
  `"./-"` names a literal `"-"` file. `src/cli_entry.zig` checks readable stream
  descriptor types (FIFO, regular file, socket) after `!isTty` so attached
  `/dev/null` character devices fall back to `"."` like `rg`.
- **Git worktree `.git`-file boundary and `info/exclude` resolution**:
  `src/search_filtering.zig` stops parent `.gitignore` traversal at any
  directory containing either a `.git/` directory or a `.git` regular file
  (unless `--no-ignore-parent` already stopped at the searched root), bounded-reads
  `.git` pointer files (`gitdir: <path>`, up to 8 KiB, relative to the worktree
  root or absolute) and optional `<gitdir>/commondir`, and loads
  `<common_git_dir>/info/exclude` (or `<gitdir>/info/exclude` when `commondir`
  is absent) before `<repo_root>/.gitignore`. Malformed, missing, empty, or
  oversized `.git` and `commondir` files remain safe boundaries without failing
  searches or performing unbounded reads. `src/search/ignore.zig` and
  `src/search/glob.zig` also keep leading-`/` anchored rules (`/*_root.log`,
  `/anchored_exclude.txt`) anchored to the ignore file's base directory when
  `match_ancestors` is false.
- **Test and parity verification**:
  - Debug `zig build check` and `ReleaseFast` `zig build check --release=fast`
    each pass `25/25` steps and all `477/477` tests (`161` library + `247` CLI
    unit + `62` CLI subprocess + `7` tool tests), up from `469` in `0.3.21`.
  - The `ReleaseFast` `0.3.22` binary passes `33` direct stdout + exit-status
    comparisons against `ripgrep 14.1.0` across piped/redirected/`/dev/null`
    stdin, main repositories, `git worktree` checkouts (`info/exclude`, outer
    parent `.gitignore` boundary, worktree `.gitignore` negation,
    `--no-ignore-parent`, `--no-ignore-vcs`, `--ignore-file`, `-u`, `--files`,
    explicit ignored file operands), malformed/empty/oversized `.git` files, and
    missing-path exit status `2`, plus `3` cross-checks against
    `git ls-files -co --exclude-standard` for relative `gitdir:` worktrees
    searched from non-root working directories (where `ripgrep 14.1.0` resolves
    relative `gitdir:` against process CWD).

Local build commands use only this task's private caches:

```sh
export ZIG_GLOBAL_CACHE_DIR="$PWD/local-state/worktree-stdin-20261113/global-cache"
/home/oleg/bin/zig build check --cache-dir local-state/worktree-stdin-20261113/local-cache --summary all
/home/oleg/bin/zig build check --release=fast --cache-dir local-state/worktree-stdin-20261113/local-cache --summary all
/home/oleg/bin/zig build --release=fast --cache-dir local-state/worktree-stdin-20261113/local-cache --summary all
```

Build logs, the parity harness/results, and the retirement accounting record are
retained under `local-state/worktree-stdin-20261113/` (outside Git).

## Installation and retirement

The `ReleaseFast` binary built from implementation commits
`663ea9ddb73a5693c1ef959c5c801f4fc413f8f2` (stdin clarity and `/dev/null`
fallback) and `1e4d1097a49d6d11129499fd96f7338f0fe9a7bc` (Git worktree `.git`
pointer-file ignores and `0.3.22` release) was installed atomically to
`/home/oleg/bin/zigrep` with mode `0755`. The installed executable reports
`zigrep 0.3.22` and has SHA-256
`a3407754da81fc6ae7302c060966d787741141c35b2350c794ff6a28654e6992`, matching
`zig-out/bin/zigrep` byte-for-byte.

All `33` `ripgrep 14.1.0` parity cases and `3` `git ls-files` relative-`gitdir`
worktree cross-checks were repeated through `/home/oleg/bin/zigrep` and passed
with identical output and exit codes.

After post-install verification, only this task's temporary build caches and
generated parity fixtures (`local-state/worktree-stdin-20261113/{global-cache,local-cache,fixtures}`)
were retired. Hashed `zig-file-audit` inventories verified zero file hardlinks
in the task directory (`11` files, `11` unique inodes), reducing allocated bytes
from `730,374,144` to `57,344` (**730,316,800 allocated bytes reclaimed**) while
preserving all pre-existing `local-state/*` directories, source, `zig-out/bin/zigrep`,
`/home/oleg/bin/zigrep`, and concise qualification records (`local-state/worktree-stdin-20261113/record.json`).
