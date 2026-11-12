# Shared development-tool sources

These are unchanged source selections, retained with their licenses and notices.
They support standalone `zig run tools/FILE.zig` entry points as well as build
steps, without depending on sibling repository paths.

| Directory | Provider | Version | Source commit |
| --- | --- | --- | --- |
| `package_version` | `zig-package-version` | 0.1.0 | `809950c81ec4b35181e8beb7e51e2b0e7160c503` |
| `process` | `zig-process` | 0.6.1 | `e9fcfccecc84f44a362b12de1bee78258b1e811f` |
| `test_support` | `zig-test-support` | 0.2.0 | `f0f54d4e8cb649af7673ca498f259b6b2f9aa25e` |
| `source_audit` | `zig-source-audit` | 0.1.1 | `9de0c09b4e8c8bfe70b733e6ef176c602918943d` |

`package_version` was copied from `~/prog/zig-package-version` at the listed
commit. The other three snapshots and their existing per-file digests were
copied from `~/prog/z_llvm/tools/vendor` at z_llvm commit
`46c07b2d98483b50863f75a205af024fc37fcee2`. The paths above are provenance only,
not build dependencies. Source-audit's full upstream archive SHA-256 is
`5c7ee8ca69a228bfd19c72883e4021c582bc4c9540a90b4dd44dccd3c2de5d08`; its full
Zig package hash is `source_audit-0.1.1-FaX7WF_oAADBJ5D5MSdARP5HboAWqUWaH3j0k8vv3gBx`.

`SHA256SUMS` covers every copied file, including licenses and provider docs.
Run `zig build verify-tool-sources` to check it using the native hashing tool.
Formatting deliberately excludes these directories. Fix shared behavior in
the provider and adopt a new revision with an explicit digest update.

Consumer policy lives outside this directory: release locations in
`versions.zon`, runner labels/reports/signals in `tools/run_checked.zig`, and
acceptance fixtures in `tools/*tests.zig`. `zig-process` owns children and
process groups; `file_command.WithProcess` composes it with borrowed log files
under a single launch/execution deadline. The source audit enforces only rules
explicitly supplied by the consumer.

The build steps verify these sources before using the tools. After an update,
run `zig build check` and `zig build check -Doptimize=ReleaseSafe`. See
[`docs/tooling.md`](../../docs/tooling.md) for commands and platform scope.
