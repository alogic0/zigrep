const std = @import("std");
const cli_entry = @import("cli_entry");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const environ = init.minimal.environ;
    const allocator = init.gpa;

    const argv = try init.minimal.args.toSlice(init.arena.allocator());

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writerStreaming(io, &stdout_buffer);
    const stdout = &stdout_writer.interface;

    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer = std.Io.File.stderr().writerStreaming(io, &stderr_buffer);
    const stderr = &stderr_writer.interface;

    const exit_code = cli_entry.runCli(io, environ, allocator, stdout, stderr, argv) catch |err| {
        if (err == error.WriteFailed) {
            if (stdout_writer.err) |write_err| {
                if (write_err == error.BrokenPipe) return;
            }
        }
        stdout.flush() catch {};
        try cli_entry.writeFatalError(stderr, argv[0], err);
        try stderr.flush();
        std.process.exit(2);
    };

    stdout.flush() catch |err| {
        if (stdout_writer.err) |write_err| {
            if (write_err == error.BrokenPipe) return;
        }
        return err;
    };
    try stderr.flush();
    if (exit_code != 0) std.process.exit(exit_code);
}

test {
    _ = @import("cli_tests.zig");
    _ = @import("cli_integration_tests.zig");
    _ = @import("cli_multiline_tests.zig");
    _ = @import("cli_reporting_tests.zig");
    _ = @import("cli_tail_tests.zig");
    _ = @import("cli_unicode_raw_byte_tests.zig");
    _ = @import("search_runner_tests.zig");
    _ = @import("search_literal_tests.zig");
}
