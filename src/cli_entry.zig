const std = @import("std");
const zigrep = @import("zigrep");
const cli = zigrep.cli;
const config = zigrep.config;
const sort_capability = zigrep.internal.sort_capability;

// Top-level CLI entry orchestration.
// This module resolves config, handles help/version, and bridges parsed CLI
// results into the dispatch layer.

pub const app_version = zigrep.app_version;

pub fn writeFatalError(writer: *std.Io.Writer, argv0: []const u8, err: anyerror) !void {
    if (err == error.CreationTimeUnavailable) {
        try writer.print("{s}\n", .{sort_capability.createdSortUnavailableMessage()});
        return;
    }

    try writer.print("error: {s}\n", .{@errorName(err)});
    if (cli.isUsageError(err)) {
        try cli.writeUsage(writer, argv0);
    }
}

pub fn runCli(
    io: std.Io,
    environ: std.process.Environ,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    argv: []const []const u8,
) !u8 {
    const resolved = try config.resolveArgs(io, environ, allocator, argv);
    defer resolved.deinit(allocator);
    const parsed = try cli.parseArgs(allocator, resolved.argv);
    defer cli.deinitParseResult(parsed, allocator);

    const read_patterns = parsed == .run and !parsed.run.list_files and usesStdin(parsed.run.pattern_files);
    const explicit_stdin = parsed == .run and !parsed.run.list_files and usesStdin(parsed.run.paths);
    const read_content = parsed == .run and !parsed.run.list_files and parsed.run.used_default_path;
    const stdin_file = std.Io.File.stdin();
    var stdin_reader = stdin_file.readerStreaming(io, &.{});
    const stdin_bytes = if (read_patterns or explicit_stdin or (read_content and !try stdin_file.isTty(io)))
        try stdin_reader.interface.allocRemaining(allocator, .unlimited)
    else
        null;
    defer if (stdin_bytes) |bytes| allocator.free(bytes);

    return execute(io, allocator, stdout, stderr, resolved.argv[0], parsed, stdin_bytes);
}

pub fn runCliWithInput(
    io: std.Io,
    environ: std.process.Environ,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    argv: []const []const u8,
    stdin_bytes: ?[]const u8,
) !u8 {
    const resolved = try config.resolveArgs(io, environ, allocator, argv);
    defer resolved.deinit(allocator);

    const parsed = try cli.parseArgs(allocator, resolved.argv);
    defer cli.deinitParseResult(parsed, allocator);

    return execute(io, allocator, stdout, stderr, resolved.argv[0], parsed, stdin_bytes);
}

fn usesStdin(paths: []const []const u8) bool {
    for (paths) |path| if (std.mem.eql(u8, path, "-")) return true;
    return false;
}

fn execute(io: std.Io, allocator: std.mem.Allocator, stdout: *std.Io.Writer, stderr: *std.Io.Writer, argv0: []const u8, parsed: cli.ParseResult, stdin_bytes: ?[]const u8) !u8 {
    switch (parsed) {
        .help => {
            try cli.writeUsage(stdout, argv0);
            return 0;
        },
        .version => {
            try stdout.print("zigrep {s}\n", .{app_version});
            return 0;
        },
        .type_list, .run => return cli.executeParsedCommand(io, allocator, stdout, stderr, parsed, stdin_bytes),
    }
}
