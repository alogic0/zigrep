const std = @import("std");
const cli_parse_helpers = @import("cli_parse_helpers.zig");
const cli_parse_state = @import("cli_parse_state.zig");
const cli_validation = @import("cli_validation.zig");
const command = @import("command.zig");
const cli_dispatch = @import("cli_dispatch.zig");

// CLI parser and usage surface.
// This module owns argument parsing, parse-time validation, and usage text.
// It intentionally does not own top-level config resolution or command dispatch.

pub const CliError = cli_parse_state.CliError;

pub const OutputOptions = command.OutputOptions;
pub const OutputFormat = command.OutputFormat;
pub const BinaryMode = command.BinaryMode;
pub const ReportMode = command.ReportMode;
pub const CliOptions = command.CliOptions;

pub const ParseResult = cli_dispatch.ParseResult;

const ParseState = cli_parse_state.ParseState;
const ParseBuffers = cli_parse_state.ParseBuffers;
const ScalarFlagResult = cli_parse_helpers.ScalarFlagResult;

pub fn parseArgs(allocator: std.mem.Allocator, argv: []const []const u8) !ParseResult {
    if (argv.len <= 1) return error.MissingPattern;

    var state: ParseState = .{};
    var buffers: ParseBuffers = .{};
    defer buffers.deinit(allocator);
    var stop_parsing_flags = false;

    var index: usize = 1;
    while (index < argv.len) : (index += 1) {
        const arg = argv[index];
        if (!stop_parsing_flags and std.mem.eql(u8, arg, "--")) {
            stop_parsing_flags = true;
            continue;
        }

        if (!stop_parsing_flags and arg.len > 1 and arg[0] == '-') {
            switch (try cli_parse_helpers.handleFlag(allocator, &state, &buffers, argv, &index)) {
                .help => return .help,
                .version => return .version,
                .handled => continue,
                .unhandled => {},
            }
            return error.UnknownFlag;
        }

        try buffers.paths.append(allocator, arg);
    }
    // Explicit patterns can occur after paths, so classify positionals only
    // after all options have been read.
    if (!state.list_files and buffers.explicit_patterns.items.len == 0 and
        buffers.pattern_files.items.len == 0 and buffers.paths.items.len != 0)
    {
        state.positional_pattern = buffers.paths.orderedRemove(0);
    }
    return cli_validation.finalizeParse(allocator, &state, &buffers);
}

pub fn deinitParseResult(parsed: ParseResult, allocator: std.mem.Allocator) void {
    cli_dispatch.deinitParseResult(parsed, allocator);
}

pub fn executeParsedCommand(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    parsed: ParseResult,
    stdin_bytes: ?[]const u8,
) !u8 {
    return cli_dispatch.executeParsedCommand(io, allocator, stdout, stderr, parsed, stdin_bytes);
}

pub fn isUsageError(err: anyerror) bool {
    return switch (err) {
        error.MissingPattern,
        error.UnknownFlag,
        error.UnknownType,
        error.MissingFlagValue,
        error.InvalidFlagValue,
        error.InvalidFlagCombination,
        error.InvalidTypeAddSpec,
        => true,
        else => false,
    };
}

pub fn writeUsage(writer: *std.Io.Writer, argv0: []const u8) !void {
    try writer.print(
        \\usage: {s} [FLAGS] PATTERN [PATH...]
        \\search recursively for PATTERN starting at each PATH; when PATH is omitted,
        \\search piped/redirected stdin, or "." if stdin is a terminal or /dev/null
        \\use PATH "-" to force stdin (including /dev/null or with other paths); "./-" for file "-"
        \\  -h, --help            show this help
        \\  -V, --version         show program version
        \\  --config-path PATH    load default flags from PATH
        \\  --no-config           ignore config file support for this run
        \\  --hidden              include hidden files
        \\  -u, --unrestricted    reduce filtering; repeat to include hidden and binary files
        \\  --files               list candidate files after filtering
        \\  -q, --quiet           suppress normal output and stop after the first result
        \\  --sort MODE           sort results ascending by: none, path, modified, accessed, created
        \\  --sortr MODE          sort results descending by: none, path, modified, accessed, created
        \\  -v, --invert-match    select non-matching lines instead of matching lines
        \\  --ignore-file PATH    load ignore rules from PATH
        \\  --no-ignore           disable ignore filtering
        \\  --no-ignore-vcs       ignore VCS ignore files like .gitignore
        \\  --no-ignore-parent    ignore parent VCS ignore files
        \\  -t TYPE              include only files matching TYPE
        \\  -T TYPE              exclude files matching TYPE
        \\  --type-add SPEC      add file type definition name:glob[,glob...]
        \\  --type-list          list known file types and exit
        \\  --follow              follow symlinks
        \\  -i, --ignore-case     search case-insensitively
        \\  -S, --smart-case      use ignore-case unless the pattern has uppercase letters
        \\  -F, --fixed-strings   treat the pattern as a literal string
        \\  -x, --line-regexp     require matches to span whole lines
        \\  -e, --regexp PATTERN  provide the search pattern explicitly
        \\  -f, --file PATH       read patterns, one per line; use - for stdin
        \\  -r, --replace TEXT    print matches with each matched span replaced by TEXT
        \\  --text                search binary files and print normal match output
        \\  --binary              search binary files but suppress matching line content
        \\  -z, --search-zip      search gzip-compressed files too
        \\  --pre CMD             run CMD on each selected file path before searching
        \\  --pre-glob GLOB       apply --pre only to paths matching GLOB
        \\  -g, --glob GLOB       include or exclude paths by glob
        \\  --iglob GLOB          include or exclude paths by case-insensitive glob
        \\  --buffered            use the simpler file-reading method
        \\  --mmap                use the faster file-reading method when possible
        \\  -E, --encoding ENC    force input encoding: auto, none, utf8, latin1, utf16le, utf16be
        \\  -U, --multiline       enable searching across multiple lines
        \\  --multiline-dotall    make '.' match newlines in multiline mode
        \\  -j, --threads N       use up to N worker threads
        \\  --max-depth N         limit entry depth from each explicit path
        \\  -M, --max-columns N   omit text lines exceeding N bytes; 0 is unlimited
        \\  --max-columns-preview
        \\                        show the start of long lines instead of omitting them
        \\  --no-max-columns-preview
        \\                        disable long-line previews
        \\  -A, --after-context N
        \\                        print N trailing context lines
        \\  -B, --before-context N
        \\                        print N leading context lines
        \\  -C, --context N       print N leading and trailing context lines
        \\  -m, --max-count N     stop after N matching lines per file
        \\  -c, --count           print matching line counts
        \\  -l, --files-with-matches
        \\                        print only matching file paths
        \\  -L, --files-without-match
        \\                        print only non-matching file paths
        \\  -o, --only-matching   print only the matched text
        \\  --json                emit newline-delimited JSON events
        \\  --stats               print search summary statistics to stderr
        \\  --null                emit NUL-delimited paths in file path output modes
        \\  --heading             group text line output by file path headings
        \\  -H, --with-filename   always print the file path
        \\  --no-filename         suppress the file path prefix
        \\  -n, --line-number     print line numbers
        \\  --no-line-number      suppress line numbers
        \\  --column              print match columns
        \\  --no-column           suppress match columns
        \\  --                    stop parsing flags
        \\Options may also follow PATTERN or PATH; short values may be attached (-A3).
        \\
    , .{argv0});
}
