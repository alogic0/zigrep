# zig-package-version

A small Zig program that updates a package version everywhere you list it.
Put the files and exact version markers in `versions.zon`, then set the version
once. Requires **Zig 0.17.0**, pinned in [.zigversion](.zigversion).

## Configuration

Create `versions.zon` as a list of file entries in the project you want to update:

```zig
.{
    .{
        .path = "build.zig.zon",
        .patterns = .{
            .{ .prefix = "    .version = \"", .suffix = "\"," },
        },
    },
    .{
        .path = "src/version.zig",
        .patterns = .{
            .{ .prefix = "pub const version = \"", .suffix = "\";" },
        },
    },
    .{
        .path = "docs/release.md",
        .patterns = .{
            .{ .prefix = "**Version:** `", .suffix = "`" },
        },
    },
}
```

Add an entry for each file that contains the version. Each pattern identifies the
text immediately before and after it. The first file supplies the current version
and must have one pattern; other files can have several. Paths are relative to
the working directory. ZON comments and trailing commas are supported.

The Markdown entry matches a line like this in `docs/release.md`:

```markdown
**Version:** `1.2.3`
```

File extensions do not affect matching. Each prefix must occur once in its file;
the updater changes only the version between that prefix and its suffix.

## Run

From the directory containing `versions.zon`, run the updater's source file:

```sh
zig run /path/to/zig-package-version/src/main.zig -- get
zig run /path/to/zig-package-version/src/main.zig -- set 1.2.4
```

Use `src/main.zig` directly if you are in this repository. Omitting `get` also
checks that all listed versions agree and prints the current version. `set`
updates every listed location, including versions that currently differ.

To choose another configuration:

```sh
zig run /path/to/zig-package-version/src/main.zig -- --config config/releases.zon set 1.2.4
```

You can also build with `zig build -Doptimize=ReleaseSafe` and use
`zig-out/bin/zig-package-version` with the same arguments. `--help` shows usage.
The program exits with status `0` on success or `1` on failure.

Versions must be canonical `MAJOR.MINOR.PATCH`, with each component in
`0..65535`. Leading zeros, prerelease labels and build metadata are rejected.
The project chooses which files to update and what the next version should be.

## Update behavior

All files and markers are checked and all replacements prepared before writing.
Updates preserve other bytes and ordinary file permissions. Each file is replaced
atomically; a later write failure triggers rollback of earlier files in reverse
order. Rollback failures are reported. This is not a crash-safe multi-file
transaction. Use a trusted configuration and a stable source tree.

See [DESIGN.md](DESIGN.md) for ownership, limits and filesystem details. The same
engine is available as module `package_version`; [tests/package](tests/package)
shows a complete caller. Extraction borrows source storage; replacement returns
a buffer that the caller frees with the same allocator.

## Development

Tests use Zig and synthetic files in disposable directories. Current verification
covers Linux x86_64; run as an ordinary user to exercise permission failures.

```sh
zig fmt --check build.zig build.zig.zon src tests
zig build test check --summary all
zig build test check -Doptimize=ReleaseSafe --summary all
(cd tests/package && zig build test --summary all)
(cd tests/package && zig build test -Doptimize=ReleaseSafe --summary all)
```

[MIT license](LICENSE). [NOTICE](NOTICE) records the original engine's provenance.
