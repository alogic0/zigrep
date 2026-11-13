const std = @import("std");
const t = @import("test_context.zig");

test "matching after-context keeps match prefixes without extending the final window" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "hit one\nhit two\nxx hit three\nnone\nhit five\n";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-A2", "hit" }, input), 0, "1:hit one\n2:hit two\n3:xx hit three\n4-none\n");
    try ctx.write("input.txt", input);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--column", "-m2", "-A2", "hit", "input.txt" }), 0, "input.txt:1:1:hit one\ninput.txt:2:1:hit two\ninput.txt:3:4:xx hit three\ninput.txt-4-none\n");
    const stats = try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-A2", "--stats", "hit" }, input);
    try t.expect(stats, 0, "1:hit one\n2:hit two\n3:xx hit three\n4-none\n");
    try std.testing.expect(std.mem.indexOf(u8, stats.stderr, "3 matches\n3 matched lines\n") != null);
}

test "max-count retains before-context group boundaries and overlapping windows" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "before\nhit two\nafter\ngap\nbefore\nhit six\nhit seven\nafter\nhit nine";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-C1", "hit" }, input), 0, "1-before\n2:hit two\n3-after\n--\n5-before\n6:hit six\n7:hit seven\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-B1", "hit" }, input), 0, "1-before\n2:hit two\n--\n5-before\n6:hit six\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-C1", "hit" }, input), 0, "1-before\n2:hit two\n3-after\n--\n5-before\n6:hit six\n7:hit seven\n8-after\n9:hit nine\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-m1", "-B1", "hit" }, input), 0, "1-before\n2:hit two\n");
}

test "matching after-context keeps all replacement captures and reported matches" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "hit hit\nhit\nhit hit\nnone\nhit\n";
    const expected = "1:[hit] [hit]\n2:[hit]\n3:[hit] [hit]\n4-none\n";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-A2", "-r", "[$1]", "(hit)" }, input), 0, expected);
    const stats = try ctx.cliInput(&.{ "--no-config", "-n", "-m2", "-A2", "--stats", "-r", "[$1]", "(hit)" }, input);
    try t.expect(stats, 0, expected);
    try std.testing.expect(std.mem.indexOf(u8, stats.stderr, "5 matches\n3 matched lines\n") != null);
}
