# Native development tools

All commands run from the repository root with Zig 0.17.0. The providers are
checked in under `tools/vendor`, with licenses, commit provenance, and a
SHA-256 ledger. Builds do not read another checkout. These are development-only
dependencies; they are not imported by the `zigrep` runtime library.

## Checks

`zig build check` checks formatting, compiles the CLI, benchmark and Unicode
generator, checks release-version consistency and provider digests, and runs
the unit and acceptance tests. `zig build check -Doptimize=ReleaseSafe` applies
that optimization mode to both the app and tools. `-Dsimd_prefilter=true` still
selects the app's optional literal prefilter.

| Command | Purpose |
| --- | --- |
| `zig build test` | Existing engine and in-process CLI tests |
| `zig build test-cli` | Compiled CLI tests using real child processes |
| `zig build test-tools` | Development-tool acceptance tests |
| `zig build fmt` | Check formatting, excluding unchanged provider snapshots |
| `zig build verify-tool-sources` | Verify every file listed in the provider ledger |
| `zig build bench-smoke` | Run a small benchmark subset |

`test-cli`, `test-tools`, and `run-checked` require Linux with a locally executable
CLI target. Other builds retain their existing target selection. Acceptance
tests use bounded capture and deadlines from `zig-process`, with fresh temporary
directories and an environment cleared of `ZIGREP_CONFIG_PATH`.

The CLI tests replace the temporary Python process checker used during the
Zig 0.17 upgrade. There were no tracked Python scripts to remove. They exercise
exit codes, a real stdin pipe, mapped and buffered files, redirected stdin,
configuration, gzip, a native preprocessor fixture, sequential/parallel output,
relative ignores, appended stdout, combined stdout/stderr, JSON events, and
concurrent warnings. The fixtures require neither Python nor shell scripts.

## Release versions

```bash
zig build version -- get
zig build version -- set 0.3.13
```

`get` checks that all configured release markers agree. `set` validates the
chosen canonical `MAJOR.MINOR.PATCH`, prepares all replacements before writing,
and preserves file permissions. Publication is atomic per file, with rollback
on write failure; it is not a crash-safe transaction across multiple files.

[`versions.zon`](../versions.zon) owns the marker locations: `build.zig.zon`
is authoritative, followed by the CLI's `app_version` in `build.zig`.
The tool updates the application release; the Zig compiler pin is configured
separately. You choose the next release. Tests run `set` only against
disposable files using the real marker configuration.

The standalone form is `zig run tools/package_version.zig -- get`. It also
accepts `--config FILE.zon` before the `get` or `set` command.

## Source audits

```bash
zig build source-audit
zig build source-audit -- --json
zig build source-audit -- --rules path/to/rules.json
```

The build command selects `src`. Additional `--include` and `--exclude` paths
can refine the selection. Use `zig run tools/source_audit.zig -- --help` for
the standalone interface. The analyzer reports structure metrics, static
imports, cycles, and unresolved imports. Metrics and cycles are advisory;
syntax errors and explicitly configured import-boundary violations exit 1.
This repo does not impose new architecture rules as part of the adoption.
The [provider README](../tools/vendor/source_audit/README.md) documents rule JSON.

## Logged commands

```bash
zig build run-checked -- smoke -- zig build bench-smoke
zig build run-checked -- --output-root tmp/checks --timeout-ms 30000 tests -- zig build test
```

`run-checked` is for noninteractive build and test commands. It takes a label
followed by `--` and a command with its arguments.
It launches the command directly and searches `PATH`, without adding a shell.
It inherits the working directory, environment, and stdin. The default output
directory is `.zig-cache/checked`, and the default deadline is 120 seconds.
Labels may contain letters, digits, hyphens, and underscores.

Each invocation creates `LABEL.log` and `LABEL.json`. The log combines stdout
and stderr without corrupting redirected or binary output. Existing results
are never overwritten; use a new label or output directory for another run.
The JSON records arguments, the deadline, outcome, termination, elapsed time,
exit code, and any supervision or cleanup error. It starts with `status:
"running"` and is atomically replaced with the finished report. A forced kill
of the runner can leave a running report.

Normal completion preserves the command's exit code; a signal maps to
`128 + signal`. Runner failures use 124 for a deadline, 125 for supervision or
cleanup failure, 127 for launch failure, and 2 for usage or setup errors.
SIGINT/SIGTERM request child-group cleanup and finalize the report with
130/143. The report distinguishes runner outcomes from commands that happen
to return those same codes.

Use `zig run tools/run_checked.zig -- ...` when a script needs the runner's
exact exit code; the `zig build` wrapper reports failed build steps using its
own exit status. No compiler-specific telemetry or artifact policy from
`z_llvm` is included.

## Provider updates

See [`tools/vendor/README.md`](../tools/vendor/README.md) for pinned revisions.
Provider files are verbatim source snapshots, excluded from project formatting.
Make shared fixes in the owning library, then explicitly update the snapshot
and ledger together. Run `zig build check` and the ReleaseSafe variant after
an update. These consumer tests exercise this repo's use of the libraries;
they do not replace each provider's own test suite.
