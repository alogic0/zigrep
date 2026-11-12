# Package-version boundary

One std-only Zig 0.17.0 owner replaces repeated version-sync engines. The
library exports Pattern, FileSpec, Options, validation, borrowed marker
extraction, owned replacement and a CLI-oriented run function returning status.
Consumers retain exact file/marker lists, primary-file choice (first entry),
compiler selection, and when/how to bump. No automatic patch/minor/major choice
or major-change prohibition is embedded in this library.

The existing contract accepts canonical numeric MAJOR.MINOR.PATCH with each
component at most 65535. Prerelease/build metadata and leading zeros are rejected.
This is a bounded release-version helper, not a full SemVer editor, AST rewrite
or browser-store validator. Markers match exact text and must occur once; there
is no heuristic search through unrelated files or regular-expression replacement.

The CLI reads versions.zon by default, or an explicit --config path. Configuration
is a top-level ZON list of FileSpec entries, without a .files wrapper. It is parsed
at runtime with Zig's standard library; syntax/type errors report the config path,
line and column. File paths stay relative to the working directory. The CLI admits
at most 1 MiB of configuration and 256 files of 1 MiB each, with up to 256 markers
per file. File paths must be unique canonical relative paths.
The primary file must have one marker. All selected files are read and every
replacement prepared before writing. A setter may repair differing valid
versions; malformed existing versions or markers fail without writes. A reader
reports the first mismatch per other file. Existing get/set diagnostics and
success output are preserved when the primary path is build.zig.zon.

Each replacement uses a temporary file and atomic rename. If a later write
fails, earlier files are restored in reverse order; rollback failure is reported.
This is not a crash-safe multi-file transaction, concurrent-writer lock or
filesystem snapshot. Use one updater in an otherwise stable source tree.
Paths can traverse parent symlinks, so use a trusted configuration and tree.
Owner/group, hard-link identity and extended metadata are not preserved by a
replacement. Tests exercise bytes, ordinary permission bits and failure paths.
The inherited writer allowed umask to strip original permission bits. Explicit
permission restoration after writing and before rename fixes this for updates
and rollback; a regression fails on the original engine and the extraction
baseline with mode 0664 and umask 077.

Extracted slices borrow source storage. Replacement returns a new allocator-owned
buffer; release it with that allocator. run owns its loaded/prepared buffers,
releases them before returning 0/1, and leaves process exit to the caller. Its
unexpected allocation/IO-writer failures remain error-union returns. The ZON CLI
uses its process arena only for bounded configuration and arguments. Acceptance
tests use Zig's standard library. CLI subprocesses run against synthetic files in
disposable directories, with bounded output and timeouts.

The original engine is moved rather than reimplemented. Config validation, dynamic
file storage, returned status and the small ZON CLI are the added production
surface. Standalone consumers vendor exact upstream source and digest receipts;
they keep `zig run tools/package_version.zig` without a sibling checkout or
changing application build-module graphs. Independent package callers use the
exported module. Qualification initially covers Linux x86_64 and the exact
installed 0.17.0 compiler; other toolchains/platforms need separate evidence.
