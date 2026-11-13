const std = @import("std");
const builtin = @import("builtin");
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
    const stdin_bytes = if (read_patterns or explicit_stdin or (read_content and try hasReadableImplicitStdin(io, stdin_file)))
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

fn hasReadableImplicitStdin(io: std.Io, stdin_file: std.Io.File) !bool {
    if (try stdin_file.isTty(io)) return false;
    return switch (builtin.os.tag) {
        .linux => blk: {
            var statx = std.mem.zeroes(std.os.linux.Statx);
            const rc = std.os.linux.statx(
                stdin_file.handle,
                "",
                std.os.linux.AT.EMPTY_PATH,
                .{ .TYPE = true },
                &statx,
            );
            if (std.os.linux.errno(rc) != .SUCCESS) break :blk false;
            break :blk switch (statx.mode & std.os.linux.S.IFMT) {
                std.os.linux.S.IFIFO,
                std.os.linux.S.IFREG,
                std.os.linux.S.IFSOCK,
                => true,
                else => false,
            };
        },
        .windows => blk: {
            const windows = std.os.windows;
            const kernel32 = struct {
                extern "kernel32" fn GetFileType(windows.HANDLE) callconv(.winapi) u32;
            };
            break :blk switch (kernel32.GetFileType(stdin_file.handle)) {
                0x0001, 0x0003 => true,
                else => false,
            };
        },
        .wasi => blk: {
            var statbuf: std.os.wasi.filestat_t = undefined;
            if (std.os.wasi.fd_fdstat_get(stdin_file.handle, &statbuf) != .SUCCESS) break :blk false;
            break :blk switch (statbuf.filetype) {
                .REGULAR_FILE, .SOCKET_DGRAM, .SOCKET_STREAM => true,
                else => false,
            };
        },
        else => blk: {
            const stat = stdin_file.stat(io) catch break :blk false;
            break :blk switch (stat.kind) {
                .named_pipe, .file, .unix_domain_socket => true,
                else => false,
            };
        },
    };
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
