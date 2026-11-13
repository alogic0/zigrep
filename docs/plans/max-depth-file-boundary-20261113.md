# Correct file depth at the maximum walk boundary

The installed `zigrep 0.3.15` lists files one directory level beyond
`--max-depth`. This conflicts with the manual test expectation that files
deeper than the limit are excluded and with ripgrep's command-line behavior.
The problem appeared while using `--files --max-depth 1` to inspect a directory
with many generated subtrees. It returned nested sources and logs instead of
only the directory's immediate files.

Minimal input: a directory `tree` containing `top.txt`, `a/child.txt` and
`a/b/grandchild.txt`. All three files may be empty (three files, zero bytes).

```
zigrep --no-config --files --no-ignore --hidden --max-depth 1 tree
rg --files --no-ignore --hidden --max-depth 1 tree
```

Expected: only `tree/top.txt`, status 0. Installed zigrep also prints
`tree/a/child.txt`, status 0. At depth 0, zigrep still lists `top.txt`, while rg
lists nothing and exits 1. The initial disposable reproducer was captured at
`/tmp/zllvm-zigrep-depth-SNzQPg`; its stdout, stderr, statuses, installed version
and binary hash are retained under
`local-state/validations/max-depth-20261113/`.

Implement the depth fix in the traversal owner, with native regressions for
depths 0, 1 and 2, ordinary search and `--files`, multiple roots and explicitly
named files. Check documented behavior before deciding how explicit files
interact with the bound. Compare outputs and statuses with rg; normalize only
documented output ordering. Do not change unrelated regex or query behavior.

Read repository instructions and the pinned Zig version. Run the required
Debug and ReleaseFast checks, update the release version and relevant docs,
commit the qualified change, then install the final qualified ReleaseFast
binary into `~/bin` using a temporary file, byte comparison and atomic rename.
Retest the installed binary against this reproducer and record source revision,
build/check commands, installed version and SHA-256. Own the source edits,
regressions, commit and installation; coordinate before any other installation.
Do not modify the caller's compiler workspace or its artifacts.

## Resolution in 0.3.16

The traversal owner now stops before entering a directory at the depth limit.
This bounds ordinary files and followed symlinks consistently. Each root has
depth 0, so explicit files remain eligible with `--max-depth 0`, while
directory roots are not descended into. The CLI help, supported-syntax guide,
and manual test plan document this rule.

Native regressions cover limits 0, 1 and 2 for search and file listing,
streaming file listing, nested independent roots, explicit files, and followed
file/directory symlinks. The direct walker tests are now included in the normal
test graph. Old walker and in-process CLI expectations that encoded the extra
file level were corrected.

Zig 0.17.0 qualification passed `zig build check` and
`zig build check --release=fast`: 25/25 build steps and 320/320 tests in each
mode. The ReleaseFast candidate matches ripgrep 15.2.0 in 23 cases for stdout,
stderr, and exit status. Only the original unsorted two-file listing needs
ordering normalization; all other multi-entry comparisons request path order
and match raw bytes, including the supplied root order.

Builds used a task-owned local cache and `ZIG_GLOBAL_CACHE_DIR` because the
shared global cache referenced a missing Zig runner. Exact commands, versions,
hashes, before/after captures, and the final source and installation record are
kept in `local-state/validations/max-depth-20261113/`. No shared cache or compiler
workspace was changed.
