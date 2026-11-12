//! Native subprocess fixture; no shell or interpreter is needed by tool tests.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.MissingMode;
    const mode = args[1];
    if (std.mem.eql(u8, mode, "preprocess")) {
        try std.Io.File.stdout().writeStreamingAll(init.io, "needle transformed\n");
    } else if (std.mem.eql(u8, mode, "emit")) {
        try std.Io.File.stdout().writeStreamingAll(init.io, "stdout\x00bytes\n");
        try std.Io.File.stderr().writeStreamingAll(init.io, "stderr bytes\n");
    } else if (std.mem.eql(u8, mode, "exit")) {
        std.process.exit(try std.fmt.parseInt(u8, args[2], 10));
    } else if (std.mem.eql(u8, mode, "sleep")) {
        try init.io.sleep(.fromSeconds(30), .awake);
    } else if (std.mem.eql(u8, mode, "ready-sleep")) {
        try std.Io.File.stdout().writeStreamingAll(init.io, "ready\n");
        try init.io.sleep(.fromSeconds(30), .awake);
    } else return error.InvalidMode;
}
