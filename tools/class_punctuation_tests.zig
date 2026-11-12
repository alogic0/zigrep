const std = @import("std");
const t = @import("test_context.zig");

test "class punctuation stays literal in plain escaped and negated forms" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for (".+?*$|(){},!\"#%&'/:;<=>@_`~") |member| {
        const plain = [_]u8{ '[', member, ']' };
        const escaped = [_]u8{ '[', '\\', member, ']' };
        const negated = [_]u8{ '[', '^', member, ']' };
        const input = [_]u8{ member, '\n' };
        try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-o", &plain }, &input), 0, &input);
        try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-o", &escaped }, &input), 0, &input);
        try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-o", &negated }, &input), 1, "");
    }
}

test "path extraction keeps punctuation ranges and class set syntax" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "{\"path\":\"local-state/validations/run-1/input.ll\"}\nlocal-state/caches/old.zig/a-b_0\nlocal-state/unknown/skip.txt\n";
    const output = "local-state/validations/run-1/input.ll\nlocal-state/caches/old.zig/a-b_0\n";
    for ([_][]const u8{
        "local-state/(validations|artifacts|caches|worktrees)/[A-Za-z0-9_./-]+",
        "local-state/(validations|artifacts|caches|worktrees)/[A-Za-z0-9_\\./-]+",
    }) |pattern| {
        try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-o", pattern }, input), 0, output);
    }
    const cases = [_]struct { pattern: []const u8, input: []const u8, expected: []const u8 }{
        .{ .pattern = "[]^.-0]+", .input = "]^./0\n", .expected = "]^./0\n" },
        .{ .pattern = "[^]]+", .input = "]a]\n", .expected = "a\n" },
        .{ .pattern = "[\\[\\]\\-\\^]+", .input = "[]-^\n", .expected = "[]-^\n" },
        .{ .pattern = "[a-]+", .input = "a-a\n", .expected = "a-a\n" },
        .{ .pattern = "[.+?*--[?*]]+", .input = ".+?*\n", .expected = ".+\n" },
        .{ .pattern = "[.+?*&&[?*]]+", .input = ".+?*\n", .expected = "?*\n" },
    };
    for (cases) |case| try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-o", case.pattern }, case.input), 0, case.expected);
}
