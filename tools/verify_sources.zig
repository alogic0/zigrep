//! Verify the exact shared tool sources before running consumer checks.
const std = @import("std");
const files = @import("vendor/test_support/src/files.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 2) return error.InvalidArguments;
    const ledger = if (args.len == 2) args[1] else "tools/vendor/SHA256SUMS";
    const bytes = try files.read(init.gpa, init.io, .{ .path = ledger, .limit = 1024 * 1024 });
    defer init.gpa.free(bytes);
    var lines = std.mem.tokenizeScalar(u8, bytes, '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len <= 66 or !std.mem.eql(u8, line[64..66], "  ")) return error.InvalidDigestLedger;
        const path = line[66..];
        var expected: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&expected, line[0..64]);
        const actual = try files.sha256(init.io, path);
        if (!std.mem.eql(u8, &expected, &actual)) {
            var buffer: [1024]u8 = undefined;
            var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
            try stderr.interface.print("source digest mismatch: {s}\n", .{path});
            try stderr.interface.flush();
            std.process.exit(1);
        }
        count += 1;
    }
    if (count == 0) return error.EmptyDigestLedger;
}
