const std = @import("std");
const t = @import("test_context.zig");

test "whole-line fixed paths preserve match absent and error statuses" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const path = "n/tmp/helper[fast]+.exe";
    const input = path ++ ".older\nprefix/" ++ path ++ "\n" ++ path ++ "\n";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxn", path }, input), 0, "3:" ++ path ++ "\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-qFx", path }, input), 0, "");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-qFx", path }, path ++ ".older\n"), 1, "");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-F", "--line-regexp", path }, "prefix/" ++ path ++ "\n"), 1, "");
    const missing = try ctx.cli(&.{ "--no-config", "-qFx", path, "absent-file" });
    try t.expect(missing, 2, "");
    try std.testing.expect(missing.stderr.len != 0);
    const malformed = try ctx.cliInput(&.{ "--no-config", "-x", "(" }, "xb\n");
    try t.expect(malformed, 2, "");
    try std.testing.expect(malformed.stderr.len != 0);
}

test "whole-line regex and pattern files constrain every alternative" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nx", "a|ab" }, "xab\nab\na\nabc\n"), 0, "2:ab\n3:a\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nx", "-e", "a", "-e", "ab" }, "xab\nab\na\nabc\n"), 0, "2:ab\n3:a\n");
    try ctx.write("patterns", "a[1]\nab\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxn", "-e", "a", "-f", "patterns" }, "a[1]x\na[1]\nab\na\nxa\n"), 0, "2:a[1]\n3:ab\n4:a\n");
    try ctx.write("regexes", "a|ab\n[0-9]+\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-xn", "-f", "regexes" }, "xab\nab\n123\nx123\n"), 0, "2:ab\n3:123\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nx", "-r", "<$word>", "(?P<word>a|ab)" }, "xab\nab\n"), 0, "2:<ab>\n");
}

test "whole-line matching retains empty CRLF Unicode and unterminated line semantics" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "a\r\n\r\n\na\nlast";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nx", "a" }, input), 0, "4:a\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nFx", "a\r" }, input), 0, "1:a\\x0D\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nx", "" }, input), 0, "3:\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nFx", "last" }, input), 0, "5:last\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-x", "" }, ""), 1, "");
    try ctx.write("empty-pattern-file", "");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-x", "-f", "empty-pattern-file" }, "\n"), 1, "");
    try ctx.write("blank-pattern", "\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fx", "-f", "blank-pattern" }, "a\n\n"), 0, "\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nix", "é" }, "xé\nÉ\n"), 0, "2:É\n");
    // Multiline reports use the starting line's prefix for the complete span.
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-nUx", "a\nb" }, "xa\nb\na\nb\n"), 0, "3:a\nb\n");
}

test "whole-line counts inversion context max-count and explicit stdin compose" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const input = "hitx\nhit\nhit\nhit\nno\nhit\n";
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxc", "hit" }, input), 0, "4\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxnv", "hit" }, input), 0, "1:hitx\n5:no\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxn", "-m2", "-C1", "hit" }, input), 0, "1-hitx\n2:hit\n3:hit\n4:hit\n");
    try ctx.write("input.txt", input);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--line-regexp", "-n", "-m1", "hit", "input.txt" }), 0, "2:hit\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-Fxn", "hit", "-" }, input), 0, "2:hit\n3:hit\n4:hit\n6:hit\n");
    const invalid = try ctx.cli(&.{ "--no-config", "--files", "-x" });
    try t.expect(invalid, 2, "");
    try std.testing.expect(invalid.stderr.len != 0);
}

test "whole-line matching survives parallel named-file execution" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for (0..12) |index| try ctx.write(try std.fmt.allocPrint(ctx.allocator(), "tree/{d:0>2}.txt", .{index}), "target.older\ntarget\nprefix-target\n");
    const sequential = try ctx.cli(&.{ "--no-config", "-j1", "-Fxn", "target", "tree" });
    try t.expectClean(sequential, 0, null);
    try std.testing.expectEqual(@as(usize, 12), std.mem.count(u8, sequential.stdout, ":2:target\n"));
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-j4", "-Fxn", "target", "tree" }), 0, sequential.stdout);
}
