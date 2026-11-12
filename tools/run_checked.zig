//! Run one command with a deadline, a merged log, and a JSON result.
const std = @import("std");
const process = @import("vendor/process/src/root.zig");
const files = @import("vendor/test_support/src/files.zig");
const json = @import("vendor/test_support/src/json.zig");
const command = @import("vendor/test_support/src/file_command.zig").WithProcess(process);

// Signal policy belongs to this CLI; process ownership stays in the provider.
var cancellation: process.Cancellation = .{};
var requested_signal: std.atomic.Value(u8) = .init(0);

fn handleSignal(signal: std.posix.SIG) callconv(.c) void {
    requested_signal.store(@intCast(@backingInt(signal)), .release);
    cancellation.request();
}

const usage =
    \\Usage: run-checked [--output-root DIR] [--timeout-ms N] LABEL -- COMMAND [ARG...]
    \\Writes LABEL.log and LABEL.json without overwriting an earlier run.
    \\Defaults: --output-root .zig-cache/checked --timeout-ms 120000
    \\
;

const Report = struct {
    schema_version: u32 = 1,
    status: []const u8 = "running",
    argv: []const []const u8,
    log: []const u8,
    timeout_ms: u32,
    outcome: ?[]const u8 = null,
    returncode: ?u8 = null,
    termination: ?struct { kind: []const u8, value: u32 } = null,
    wall_ns: u64 = 0,
    failure_phase: ?[]const u8 = null,
    failure: ?[]const u8 = null,
    cleanup_failure: ?[]const u8 = null,
};

pub fn main(init: std.process.Init) void {
    if (@import("builtin").os.tag == .linux) {
        const action: std.posix.Sigaction = .{ .handler = .{ .handler = handleSignal }, .mask = std.posix.sigemptyset(), .flags = 0 };
        std.posix.sigaction(.INT, &action, null);
        std.posix.sigaction(.TERM, &action, null);
    }
    const code = run(init) catch |err| {
        var buffer: [512]u8 = undefined;
        var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
        stderr.interface.print("run-checked: {s}\n{s}", .{ @errorName(err), usage }) catch {};
        stderr.interface.flush() catch {};
        std.process.exit(2);
    };
    std.process.exit(code);
}

fn run(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    var output_root: []const u8 = ".zig-cache/checked";
    var timeout_ms: u32 = 120_000;
    var i: usize = 1;
    while (i < args.len and std.mem.startsWith(u8, args[i], "--")) {
        if (std.mem.eql(u8, args[i], "--help")) {
            try std.Io.File.stdout().writeStreamingAll(init.io, usage);
            return 0;
        }
        if (i + 1 == args.len) return error.InvalidArguments;
        if (std.mem.eql(u8, args[i], "--output-root")) {
            output_root = args[i + 1];
        } else if (std.mem.eql(u8, args[i], "--timeout-ms")) {
            timeout_ms = try std.fmt.parseInt(u32, args[i + 1], 10);
            if (timeout_ms == 0) return error.InvalidTimeout;
        } else return error.InvalidArguments;
        i += 2;
    }
    if (i + 2 >= args.len or !std.mem.eql(u8, args[i + 1], "--")) return error.InvalidArguments;
    const label = args[i];
    if (label.len == 0) return error.InvalidLabel;
    for (label) |c| if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return error.InvalidLabel;
    const argv = args[i + 2 ..];
    if (argv[0].len == 0) return error.InvalidArguments;
    try std.Io.Dir.cwd().createDirPath(init.io, output_root);
    const log_path = try std.fs.path.join(a, &.{ output_root, try std.fmt.allocPrint(a, "{s}.log", .{label}) });
    const report_path = try std.fs.path.join(a, &.{ output_root, try std.fmt.allocPrint(a, "{s}.json", .{label}) });
    const log = try files.createLog(init.io, .{ .path = log_path, .exclusive = true });
    defer log.close(init.io);
    var report: Report = .{ .argv = argv, .log = log_path, .timeout_ms = timeout_ms };
    json.writeAtomic(a, init.io, .{ .path = report_path, .replace = false }, report) catch |err| {
        std.Io.Dir.cwd().deleteFile(init.io, log_path) catch {};
        return err;
    };

    const result = try command.run(a, init.io, .{
        .spawn = .{
            .argv = argv,
            .search_path = true,
            .launch_timeout_ms = timeout_ms,
            .environ_map = init.environ_map,
            .stdin = .inherit,
            .stdout = .{ .file = log },
            .stderr = .{ .file = log },
            .cancellation = &cancellation,
        },
        .timeout_ms = timeout_ms,
        .cancel_grace_ms = 1000,
    });
    report.status = "finished";
    report.outcome = @tagName(result.outcome);
    report.wall_ns = result.wall_ns;
    if (result.term) |term| {
        report.termination = .{ .kind = @tagName(term), .value = switch (term) {
            .exited => |value| value,
            .signal, .stopped => |value| @backingInt(value),
            .unknown => |value| value,
        } };
    }
    var code: u8 = switch (result.outcome) {
        .completed => if (result.term) |term| switch (term) {
            .exited => |value| @intCast(value),
            .signal => |value| @intCast(@min(255, 128 + @as(u32, @backingInt(value)))),
            else => 125,
        } else 125,
        .timed_out => 124,
        .canceled => 128 + requested_signal.load(.acquire),
        .output_limit => 125,
        .failed => |failure| blk: {
            report.failure_phase = @tagName(failure.phase);
            report.failure = @errorName(failure.cause);
            if (failure.cause == error.Timeout) {
                report.outcome = "timed_out";
                break :blk 124;
            }
            if (failure.cause == error.Canceled and cancellation.isRequested()) {
                report.outcome = "canceled";
                break :blk 128 + requested_signal.load(.acquire);
            }
            break :blk if (failure.phase == .launch) @as(u8, 127) else 125;
        },
    };
    if (result.cleanup_failure) |err| {
        report.cleanup_failure = @errorName(err);
        code = 125;
    }
    report.returncode = code;
    try json.writeAtomic(a, init.io, .{ .path = report_path, .replace = true }, report);
    var buffer: [512]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("{s}: {s} (exit {d})\nlog: {s}\nreport: {s}\n", .{ label, report.outcome.?, code, log_path, report_path });
    try stdout.interface.flush();
    return code;
}
