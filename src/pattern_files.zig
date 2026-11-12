//! Resolve file-backed patterns at execution time, keeping argument parsing pure.
const std = @import("std");
const command = @import("command.zig");
const appendEscapedRegexLiteral = @import("cli_validation.zig").appendEscapedRegexLiteral;

pub fn usesStdin(paths: []const []const u8) bool {
    for (paths) |path| if (std.mem.eql(u8, path, "-")) return true;
    return false;
}

pub fn resolve(io: std.Io, allocator: std.mem.Allocator, options: command.CliOptions, stdin_bytes: ?[]const u8) ![]u8 {
    var combined: std.ArrayList(u8) = .empty;
    defer combined.deinit(allocator);
    var count: usize = 0;
    if (options.has_inline_pattern) try appendBranch(allocator, &combined, &count, options.pattern, false);
    var stdin_used = false;
    for (options.pattern_files) |path| {
        const from_stdin = std.mem.eql(u8, path, "-");
        const bytes = if (from_stdin) blk: {
            if (stdin_used) break :blk "";
            stdin_used = true;
            break :blk stdin_bytes orelse "";
        } else try std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .unlimited);
        defer if (!from_stdin) allocator.free(bytes);
        var start: usize = 0;
        while (start < bytes.len) {
            const end = std.mem.indexOfScalarPos(u8, bytes, start, '\n') orelse bytes.len;
            const line = std.mem.trimEnd(u8, bytes[start..end], "\r");
            try appendBranch(allocator, &combined, &count, line, options.fixed_strings);
            start = end + 1;
        }
    }
    // An empty pattern source has no alternatives. A blank line, in contrast,
    // contributes an empty pattern and matches every line.
    if (count == 0) try combined.appendSlice(allocator, "\\b\\B");
    return combined.toOwnedSlice(allocator);
}

fn appendBranch(allocator: std.mem.Allocator, combined: *std.ArrayList(u8), count: *usize, pattern: []const u8, fixed: bool) !void {
    if (count.* != 0) try combined.append(allocator, '|');
    try combined.appendSlice(allocator, "(?:");
    if (fixed) try appendEscapedRegexLiteral(combined, allocator, pattern) else try combined.appendSlice(allocator, pattern);
    try combined.append(allocator, ')');
    count.* += 1;
}
