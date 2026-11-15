//! Anonymous regressions for multiple fixed patterns with shared prefixes.
const std = @import("std");
const t = @import("test_context.zig");

test "fixed pattern files share prefixes and preserve dense selected lines and counts" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    var patterns: std.Io.Writer.Allocating = .init(ctx.allocator());
    var input: std.Io.Writer.Allocating = .init(ctx.allocator());
    var expected: std.Io.Writer.Allocating = .init(ctx.allocator());
    const prefix = "local-state/build/compiler/artifacts/shared-prefix/";
    const digest: [64]u8 = @splat('a');
    for (0..41) |index| try patterns.writer.print("{s}{d:0>3}/compiler[fast]+.exe\n", .{ prefix, index });
    for (0..2048) |index| {
        const path = try std.fmt.allocPrint(ctx.allocator(), "{s}{d:0>3}/compiler[fast]+.exe", .{ prefix, index % 82 });
        try input.writer.print("{s}  {s}\n", .{ digest, path });
        if (index % 82 < 41) try expected.writer.print("{d}:{s}  {s}\n", .{ index + 1, digest, path });
    }
    try ctx.write("patterns", patterns.written());
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "-f", "patterns" }, input.written()), 0, expected.written());
    const count = try std.fmt.allocPrint(ctx.allocator(), "{d}\n", .{std.mem.count(u8, expected.written(), "\n")});
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fc", "-f", "patterns" }, input.written()), 0, count);
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-F", "-f", "patterns" }, "no matching compiler\n"), 1, "");
}

test "fixed alternatives retain duplicates ordering overlaps and replacement spans" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("patterns", "ab\na\nab\nbc\n");
    const input = "ababa abc\nnone\n";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "-f", "patterns" }, input), 0, "1:1:ab\n1:3:ab\n1:5:a\n1:7:ab\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "-r", "<$0>", "-f", "patterns" }, input), 0, "1:<ab><ab><a> <ab>c\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fo", "-e", "a", "-f", "patterns" }, "abc\n"), 0, "a\nbc\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fo", "-e", "abcd", "-e", "b", "-e", "bc" }, "zabcd abc\n"), 0, "abcd\nb\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fnv", "-f", "patterns" }, input), 0, "2:none\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "-m1", "-A1", "-f", "patterns" }, input), 0, "1:ababa abc\n2-none\n");
}

test "fixed alternatives retain empty Unicode raw byte and multiline behavior" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("patterns", "ab\n\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "-f", "patterns" }, "abé\n"), 0, "1:1:ab\n1:5:\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fn", "-f", "patterns" }, "\nplain\n"), 0, "1:\n2:plain\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "-f", "patterns" }, ""), 1, "");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fno", "--column", "-e", "é", "-e", "ab" }, "\xfféab\r\n"), 0, "1:2:é\n1:4:ab\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-FUno", "-e", "ab\ncd", "-e", "ab" }, "ab\ncd\nab\n"), 0, "1:ab\ncd\n3:ab\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fio", "-e", "é", "-e", "ab" }, "ÉAB\n"), 0, "É\nAB\n");
}

test "fixed alternative JSON submatches preserve ordered byte spans" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for ([_][]const u8{ "-F", "-Fo" }, [_]usize{ 1, 3 }) |flags, match_count| {
        const result = try ctx.cliInput(&.{ "--no-config", "--json", flags, "-e", "ab", "-e", "a" }, "ababa\n");
        try t.expectClean(result, 0, null);
        var lines = std.mem.tokenizeScalar(u8, result.stdout, '\n');
        _ = lines.next();
        const texts = [_][]const u8{ "ab", "ab", "a" };
        for (texts[0..match_count], 0..) |text, index| {
            const event = try t.json.parse(ctx.allocator(), lines.next().?);
            defer event.deinit();
            try std.testing.expectEqualStrings("match", try t.json.textField(event.value, "type"));
            const submatches = try t.json.arr(try t.json.field(event.value, "data"), "submatches");
            try std.testing.expectEqual(@as(usize, 1), submatches.len);
            const match = submatches[0];
            try std.testing.expectEqualStrings(text, try t.json.textField(try t.json.field(match, "match"), "text"));
            try std.testing.expectEqual(@as(i64, @intCast(index * 2)), try t.json.integer(try t.json.field(match, "start")));
            try std.testing.expectEqual(@as(i64, @intCast(index * 2 + text.len)), try t.json.integer(try t.json.field(match, "end")));
        }
    }
}

test "thousands of literal patterns retain parallel file selection and whole-line matching" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    var patterns: std.Io.Writer.Allocating = .init(ctx.allocator());
    for (0..4096) |index| try patterns.writer.print("shared/long/path/{d:0>4}/compiler[fast]+.o\n", .{index});
    try ctx.write("patterns", patterns.written());
    for (0..32) |index| {
        const path = try std.fmt.allocPrint(ctx.allocator(), "tree/{d:0>2}.txt", .{index});
        try ctx.write(path, if (index % 2 == 0) "shared/long/path/4095/compiler[fast]+.o\n" else "no product here\n");
    }
    const sequential = try ctx.cli(&.{ "--no-config", "-j1", "-Fl", "-f", "patterns", "tree" });
    try t.expectClean(sequential, 0, null);
    try std.testing.expectEqual(@as(usize, 16), std.mem.count(u8, sequential.stdout, "\n"));
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-j4", "-Fl", "-f", "patterns", "tree" }), 0, sequential.stdout);
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxn", "-f", "patterns" }, "shared/long/path/4095/compiler[fast]+.o.older\nshared/long/path/4095/compiler[fast]+.o\n"), 0, "2:shared/long/path/4095/compiler[fast]+.o\n");
}
