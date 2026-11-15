# zigrep

`zigrep` is a Zig-native grep-style search tool with an automata-friendly regex
engine and a small ripgrep-style CLI.

## Requirements

- Zig 0.17.0, pinned in `.zigversion` and required by `build.zig.zon`.

## Build

From the repository root:

```bash
zig build
```

This builds the CLI and installs it under:

```text
zig-out/bin/zigrep
```

## Test

Run the full test suite:

```bash
zig build test
```

The regex dependency is a checked-in, hash-pinned source archive; builds need no
runtime download. See [vendor/README.md](vendor/README.md) for provenance and
[docs/shared-regex.md](docs/shared-regex.md) for the migration and matching fixes.
Dependency tests are separate from the CLI tests.

The optional literal SIMD prefilter remains available with
`zig build test -Dsimd_prefilter=true` and defaults to off.

Run the benchmark harness:

```bash
zig build bench
```

## Development tools

Run the combined build, formatting, version-consistency, source-digest, unit,
and subprocess checks with `zig build check`. The subprocess tests and logged
command runner currently require a native Linux host.

```bash
zig build test-cli                     # exercise the compiled CLI
zig build test-tools                   # test tools in disposable workspaces
zig build version -- get               # check the application release version
zig build version -- set 0.3.23         # choose and synchronize a new release
zig build source-audit                 # source metrics and import graph summary
zig build source-audit -- --json       # machine-readable audit
zig build run-checked -- smoke -- zig build bench-smoke
```

The tools are native Zig and include pinned provider sources, so they need no
Python interpreter or sibling checkouts. See [docs/tooling.md](docs/tooling.md)
for command options, test coverage, and source provenance.

## Run

Run through the Zig build step:

```bash
zig build run -- PATTERN [PATH...]
```

Examples:

```bash
zig build run -- needle src
zig build run -- --text --no-filename needle .
zig build run -- -j 4 --max-depth 2 needle src docs
zig build run -- --max-columns 200 --max-columns-preview needle src
zig build run -- -Fqx 'n/tmp/helper' open-files.txt
```

Run the built binary directly:

```bash
./zig-out/bin/zigrep PATTERN [PATH...]
```

When `PATH` is omitted, `zigrep` automatically searches piped or redirected
stdin and falls back to `"."` when stdin is a terminal or `/dev/null`:

```bash
printf 'alpha\nbeta\n' | ./zig-out/bin/zigrep --no-config 'alpha'
```

Pass `"-"` explicitly to force reading stdin even when `/dev/null` is attached
or when combining stdin with file and directory paths; use `"./-"` for a file
literally named `"-"`.

## Install

To build and install into the default local prefix:

```bash
zig build install
```

That places the binary under:

```text
zig-out/bin/zigrep
```

To install into a custom prefix:

```bash
zig build install --prefix /usr/local
```

Then run:

```bash
/usr/local/bin/zigrep PATTERN [PATH...]
```

## Exit Codes

- `0` if at least one match was found
- `1` if no matches were found
- `2` for CLI or runtime errors

## Supported Syntax

Regex and CLI scope are documented in:

- [docs/supported-syntax.md](docs/supported-syntax.md)
- [docs/invalid-utf8-semantics.md](docs/invalid-utf8-semantics.md)

That document also explains the `--buffered` and `--mmap` options in
non-technical terms.

## Invalid UTF-8 Behavior

`zigrep` can search files that contain invalid UTF-8 bytes.

- By default, binary-looking files may still be skipped by heuristic.
- `--text` disables that binary-file skipping and forces the file through the matcher.
- Once a file is searched, invalid UTF-8 is matched against the original file bytes through the raw-byte matcher path.
- Invalid bytes and unsafe control bytes are printed as `\xNN` escapes instead of being written raw to the terminal.

The exact matching rules are documented in
[docs/invalid-utf8-semantics.md](docs/invalid-utf8-semantics.md).

## Project Notes

Almost all parts of this project were developed with AI-assisted code writing and review.
Final design and code decisions remain project-owned.
