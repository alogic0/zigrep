const std = @import("std");
const t = @import("test_context.zig");

test "generated JSONL preserves dense output numbering matching and context" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    var input: std.Io.Writer.Allocating = .init(ctx.allocator());
    var numbered: std.Io.Writer.Allocating = .init(ctx.allocator());
    var matching: std.Io.Writer.Allocating = .init(ctx.allocator());
    const padding: [512]u8 = @splat('x');
    for (0..1024) |i| {
        const line = try std.fmt.allocPrint(ctx.allocator(), "{{\"metadata\":{d},\"pad\":\"{s}\"}}\n", .{ i, padding });
        try input.writer.writeAll(line);
        try numbered.writer.print("{d}:2:{s}", .{ i + 1, line });
        try matching.writer.print("{d}:2:\"metadata\":\n", .{i + 1});
    }
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-F", "\"metadata\":" }, input.written()), 0, input.written());
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "--column", "\"metadata\":" }, input.written()), 0, numbered.written());
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "\"metadata\":" }, input.written()), 0, matching.written());
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-F", "-C1", "\"metadata\":" }, input.written()), 0, input.written());
    const sparse = try std.fmt.allocPrint(ctx.allocator(), "778:2:{{\"metadata\":777,\"pad\":\"{s}\"}}\n", .{padding});
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "--column", "\"metadata\":777," }, input.written()), 0, sparse);
}

test "many matches on one unterminated line retain byte columns and captures" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    var input: std.Io.Writer.Allocating = .init(ctx.allocator());
    var expected: std.Io.Writer.Allocating = .init(ctx.allocator());
    for (0..2048) |i| {
        try input.writer.writeAll("word ");
        try expected.writer.print("1:{d}:<word>\n", .{i * 5 + 1});
    }
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-no", "--column", "-r", "<$1>", "(word)" }, input.written()), 0, expected.written());
}

test "offset iteration retains sparse CRLF Unicode and document boundaries" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "first\r\n\r\né hit hit\r\nlast hit";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "hit" }, input), 0, "3:4:hit\n3:8:hit\n4:6:hit\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-no", "(?-m:^first)|(?-m:hit$)" }, input), 0, "1:first\n4:hit\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-C1", "é" }, input), 0, "2-\\x0D\n3:é hit hit\\x0D\n4-last hit\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "é" }, "\xff éé\n"), 0, "1:3:é\n1:5:é\n");
}
