const t = @import("test_context.zig");

test "raw-byte VM fallback preserves Unicode repetition captures and zero-width progress" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-no", "ж+" }, "\xffжж\n"), 0, "1:жж\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-r", "<$1>", "(ж+)" }, "\xffжж\n"), 0, "1:\\xFF<жж>\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-n", "-r", "<$1>", "(ab)+c" }, "\xffababc\n"), 0, "1:\\xFF<ab>\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "-no", "--column", "^+" }, "\xffabc\n"), 0, "1:1:\n");
}
