//! Regression cases from the rg invocations in Codex session 01a1c2b0.
const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

test "session search flags work after patterns and paths with attached values" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("src/a.zig", "before\nneedle\nafter\nNEEDLE\n");
    try ctx.write("src/other.txt", "needle excluded\n");
    try t.expectClean(try ctx.cli(&.{ "-n", "needle", "src", "-g", "*.zig", "--max-count", "1" }), 0, "src/a.zig:2:needle\n");
    try t.expectClean(try ctx.cli(&.{ "-n", "-A1", "needle", "src/a.zig" }), 0, "2:needle\n3-after\n");
    try t.expectClean(try ctx.cli(&.{ "needle", "src/a.zig", "-nB1" }), 0, "1-before\n2:needle\n");
    try t.expectClean(try ctx.cli(&.{ "needle", "src/a.zig", "-ni", "--max-count=1" }), 0, "2:needle\n");
    try t.expectClean(try ctx.cli(&.{ "src/a.zig", "-ne", "needle" }), 0, "2:needle\n");
    try t.expectClean(try ctx.cli(&.{ "--regexp=needle", "src/a.zig", "--context=1" }), 0, "before\nneedle\nafter\n");
    try ctx.write("--version", "needle\n");
    try t.expectClean(try ctx.cli(&.{ "needle", "--", "--version" }), 0, "needle\n");
}

test "pattern files compose literal paths regexes and explicit patterns" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("paths", "cache/a[1].zig\r\ncache/b+file.zig");
    try ctx.write("manifest.sha256", "abc cache/a[1].zig\nmiss cache/a1.zig\ndef cache/b+file.zig\nextra\n");
    try t.expectClean(try ctx.cli(&.{ "-F", "-f", "paths", "manifest.sha256" }), 0, "abc cache/a[1].zig\ndef cache/b+file.zig\n");
    try t.expectClean(try ctx.cli(&.{ "manifest.sha256", "-lFfpaths", "--glob", "*.sha256" }), 0, "manifest.sha256\n");
    try ctx.write("more", "^extra$\n");
    try t.expectClean(try ctx.cli(&.{ "-fmore", "-e", "^abc", "manifest.sha256" }), 0, "abc cache/a[1].zig\nextra\n");
    try t.expectClean(try ctx.cli(&.{ "--file=paths", "-F", "-e", "extra", "manifest.sha256" }), 0, "abc cache/a[1].zig\ndef cache/b+file.zig\nextra\n");
    const missing = try ctx.cli(&.{ "-f", "absent", "manifest.sha256" });
    try t.expect(missing, 2, "");
    try testing.expect(missing.stderr.len != 0);
}

test "empty pattern files differ from blank patterns and can read stdin" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("empty", "");
    try ctx.write("blank", "\n");
    try ctx.write("input.txt", "alpha\nbeta\n");
    try t.expectClean(try ctx.cli(&.{ "-f", "empty", "input.txt" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "-v", "-f", "empty", "input.txt" }), 0, "alpha\nbeta\n");
    try t.expectClean(try ctx.cli(&.{ "-f", "blank", "input.txt" }), 0, "alpha\nbeta\n");
    try t.expectClean(try ctx.cli(&.{ "-f", "empty", "-e", "beta", "input.txt" }), 0, "beta\n");
    try t.expectClean(try ctx.cliInput(&.{ "-f", "-", "input.txt" }, "alpha\n"), 0, "alpha\n");
    try ctx.write("patterns", "beta\n");
    try t.expectClean(try ctx.cliInput(&.{ "-f", "patterns" }, "alpha\nbeta\n"), 0, "beta\n");
}

test "config controls can follow search options without consuming pattern values" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("config", "--ignore-case\n");
    try ctx.write("input.txt", "NEEDLE\n--no-config\n");
    try ctx.env.put("ZIGREP_CONFIG_PATH", try ctx.path("config"));
    try t.expectClean(try ctx.cli(&.{ "-n", "needle", "input.txt", "--no-config" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "-n", "-e", "--no-config", "input.txt" }), 0, "2:--no-config\n");
    try t.expectClean(try ctx.cli(&.{ "-n", "needle", "input.txt", "--config-path=config" }), 0, "1:NEEDLE\n");
}

test "file listing ignores stdin and supports unrestricted listing with late globs" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("nested/.hidden.py", "\x00");
    try ctx.write("nested/source.zig", "pub fn main() void {}\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "-uuu", "nested", "-g", "*.py" }), 0, "nested/.hidden.py\n");
    try t.expectClean(try ctx.cliInput(&.{ "--files", "-g", "*.zig" }, "ignored piped input\n"), 0, "nested/source.zig\n");

    // File listing and explicit path searches must not wait for a producer's EOF.
    for ([_][]const []const u8{ &.{ "--files", "nested" }, &.{ "pub fn", "nested/source.zig" }, &.{"--version"} }) |args| {
        var spawn = try ctx.spawnOptions(t.options.binary, args);
        spawn.stdin = .pipe;
        var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
        defer child.deinit();
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(5_000));
    }
}

test "session anchored patterns search every line and preserve boundaries in match iteration" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const text = "comment\npub fn first() void {}\nconst ignored = 1;\nfn second() void {}\n";
    try t.expectClean(try ctx.cliInput(&.{ "-n", "^pub fn|^fn " }, text), 0, "2:pub fn first() void {}\n4:fn second() void {}\n");
    try t.expectClean(try ctx.cliInput(&.{ "-c", "^gate-end$" }, "gate-begin\ngate-end\nnoise\ngate-end\n"), 0, "2\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "^a|b" }, "ababa\n"), 0, "a\nb\nb\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "\\bfoo" }, "foofoo foo\n"), 0, "foo\nfoo\n");
}
