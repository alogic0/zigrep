//! Lower POSIX ASCII classes for the pinned regex provider without modifying it.
const std = @import("std");

pub fn expand(allocator: std.mem.Allocator, pattern: []const u8, multiline: bool) !?[]u8 {
    if (std.mem.indexOf(u8, pattern, "[:") == null) return null;
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    var depth: usize = 0;
    var first_member = false;
    var can_negate = false;
    var i: usize = 0;
    while (i < pattern.len) {
        const byte = pattern[i];
        if (byte == '\\' and i + 1 < pattern.len) {
            try result.appendSlice(allocator, pattern[i .. i + 2]);
            i += 2;
            first_member = false;
            can_negate = false;
            continue;
        }
        if (depth != 0 and std.mem.startsWith(u8, pattern[i..], "[:")) {
            if (std.mem.indexOf(u8, pattern[i + 2 ..], ":]")) |end| {
                if (members(pattern[i + 2 ..][0..end], multiline)) |replacement| {
                    try result.appendSlice(allocator, replacement);
                    i += end + 4;
                    first_member = false;
                    can_negate = false;
                    continue;
                }
            }
        }
        switch (byte) {
            '[' => {
                depth += 1;
                first_member = true;
                can_negate = true;
            },
            ']' => {
                if (depth != 0 and !first_member) depth -= 1;
                first_member = false;
                can_negate = false;
            },
            '^' => {
                if (!can_negate) first_member = false;
                can_negate = false;
            },
            else => {
                first_member = false;
                can_negate = false;
            },
        }
        try result.append(allocator, byte);
        i += 1;
    }
    return try result.toOwnedSlice(allocator);
}

fn members(name: []const u8, multiline: bool) ?[]const u8 {
    // Line-oriented searches never consume LF, including through a named class.
    const classes = .{
        .{ "alnum", "0-9A-Za-z" },
        .{ "alpha", "A-Za-z" },
        .{ "ascii", if (multiline) "\\x00-\\x7f" else "\\x00-\\x09\\x0b-\\x7f" },
        .{ "blank", "\\x09\\x20" },
        .{ "cntrl", if (multiline) "\\x00-\\x1f\\x7f" else "\\x00-\\x09\\x0b-\\x1f\\x7f" },
        .{ "digit", "0-9" },
        .{ "graph", "\\x21-\\x7e" },
        .{ "lower", "a-z" },
        .{ "print", "\\x20-\\x7e" },
        .{ "punct", "\\x21-\\x2f\\x3a-\\x40\\x5b-\\x60\\x7b-\\x7e" },
        .{ "space", if (multiline) "\\x09-\\x0d\\x20" else "\\x09\\x0b-\\x0d\\x20" },
        .{ "upper", "A-Z" },
        .{ "word", "0-9A-Z_a-z" },
        .{ "xdigit", "0-9A-Fa-f" },
    };
    inline for (classes) |class| {
        if (std.mem.eql(u8, name, class[0])) return class[1];
    }
    return null;
}
