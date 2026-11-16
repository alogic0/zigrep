//! Synthetic coverage for the shared VM's local word-boundary context lookup.
const std = @import("std");
const t = @import("test_context.zig");

const pattern = "\\bShape\\b|shape ==|shape !=";

test "boundary alternations preserve misses and late matching lines on growing inputs" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for ([_]usize{ 1024, 8192, 65536 }) |length| {
        const prefix = try ctx.allocator().alloc(u8, length);
        @memset(prefix, 'x');
        try ctx.write("miss.txt", prefix);
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-n", "-e", pattern, "miss.txt" }), 1, "");
        try ctx.write("late.txt", try std.fmt.allocPrint(ctx.allocator(), "{s}\nShape\nshape ==\nshape !=\n", .{prefix}));
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-n", "-e", pattern, "late.txt" }), 0, "2:Shape\n3:shape ==\n4:shape !=\n");
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-c", "-e", pattern, "late.txt" }), 0, "3\n");
    }
}

test "boundary captures preserve Unicode context and malformed byte classification" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("context.txt", "éShape Shape\n\xffShape\xff\nShape2\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-n", "-o", "-e", pattern, "context.txt" }), 0, "1:Shape\n2:Shape\n");
    // Raw half-boundaries retain the provider's invalid-byte-as-nonword rule.
    // rg suppresses this assertion beside invalid UTF-8; this is existing policy.
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-no", "-e", "\\b{start-half}Shape\\b{end-half}", "context.txt" }), 0, "1:Shape\n2:Shape\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-no", "-r", "<$1>", "-e", "\\b(Shape)\\b|shape ==|shape !=", "context.txt" }), 0, "1:<Shape>\n2:<Shape>\n");
}
