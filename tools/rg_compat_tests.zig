//! Regression cases from the rg invocations in Codex session 01a1c2b0.
const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

test "empty-capable patterns avoid adjacent empty matches and phantom trailing lines" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for ([_][]const u8{ "a*", "a?", "(a*)" }) |pattern| {
        for ([_][]const u8{ "a\n", "a" }) |input| {
            try t.expectClean(try ctx.cliInput(&.{ "-no", pattern }, input), 0, "1:a\n");
            try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", pattern }, input), 0, "1:1:a\n");
            try t.expectClean(try ctx.cliInput(&.{ "-no", "-r", "X", pattern }, input), 0, "1:X\n");
            try t.expectClean(try ctx.cliInput(&.{ "-n", "-r", "X", pattern }, input), 0, "1:X\n");
            try t.expectClean(try ctx.cliInput(&.{ "-n", pattern }, input), 0, "1:a\n");
            try t.expectClean(try ctx.cliInput(&.{ "-c", pattern }, input), 0, "1\n");
        }
        try t.expectClean(try ctx.cliInput(&.{ "-no", pattern }, "a\nb\na\n"), 0, "1:a\n2:\n2:\n3:a\n");
        try t.expectClean(try ctx.cliInput(&.{ "-no", pattern }, ""), 1, "");
    }
}

test "standalone zero-width matches retain real line boundaries and replacement captures" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "" }, "a\n"), 0, "1:1:\n1:2:\n");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "" }, "a"), 0, "1:1:\n1:2:\n");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "^|$" }, "a\nb\n"), 0, "1:1:\n1:2:\n2:1:\n2:2:\n");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "$" }, "a"), 0, "1:2:\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-r", "X", "" }, "a\n"), 0, "1:XaX\n");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "-r", "<$1>", "(a*)" }, "a\n"), 0, "1:<a>\n");
    for ([_][]const u8{ "", "^", "$" }) |pattern| {
        try t.expectClean(try ctx.cliInput(&.{ "-no", pattern }, "\n"), 0, "1:\n");
        try t.expectClean(try ctx.cliInput(&.{ "-no", "-r", "X", pattern }, ""), 1, "");
    }
}

test "empty-match iteration advances across Unicode scalars raw bytes and multiline matches" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "a*" }, "éa\n"), 0, "1:1:\n1:3:a\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-r", "X", "" }, "é\n"), 0, "1:XéX\n");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "--column", "a*" }, "\xffa\n"), 0, "1:1:\n1:2:a\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-r", "X", "" }, "\xff\n"), 0, "1:X\\xFFX\n");
    try t.expectClean(try ctx.cliInput(&.{ "-Uno", "a\\nb|$" }, "a\nb"), 0, "1:a\nb\n");
    // Explicit multiline iteration retains its documented whole-buffer EOF.
    try t.expectClean(try ctx.cliInput(&.{ "-Uno", "--column", "" }, "a\nb"), 0, "1:1:\n1:2:\n2:1:\n2:2:\n");
}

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

test "session globs use basenames cwd paths recursive exclusions and rule order" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for ([_][]const u8{ "src/a.zig", "src/b.txt", "src/deep/c.zig", "source-dir/data.txt", "source.zig", "vendor/root.zig", "nested/vendor/deep.zig", ".git/objects/blob", ".hidden.zig" }) |path| {
        try ctx.write(path, "needle\n");
    }
    try t.expectClean(try ctx.cli(&.{ "--files", "-g", "*source*", "--sort", "path" }), 0, "source.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "src", "-g", "src/*.zig" }), 0, "src/a.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", try ctx.path("src"), "-g", "src/*.zig" }), 0, try std.fmt.allocPrint(ctx.allocator(), "{s}/src/a.zig\n", .{ctx.root}));
    try t.expectClean(try ctx.cli(&.{ "--files", "-uuu", "-g", "!**/vendor/**", "-g", "!**/.git/**", "--sort", "path" }), 0, ".hidden.zig\nsource-dir/data.txt\nsource.zig\nsrc/a.zig\nsrc/b.txt\nsrc/deep/c.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "--hidden", "-g", "!\\.git/**", "-g", ".git/objects/blob" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "--files", "src", "-g", "!src/**", "-g", "src/a.zig" }), 0, "src/a.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "src", "-g", "src/a.zig", "-g", "!src/**" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "--files", "-g", "*.absent" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "--files", "src/a.zig", "-g", "*.txt" }), 0, "src/a.zig\n");
    try t.expectClean(try ctx.cli(&.{ "needle", "src/a.zig", "-g", "*.txt" }), 0, "needle\n");
}

test "file globs override hidden and ignored files but preserve ignored directory pruning" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write(".gitignore", "cache/\n*.zig\n");
    for ([_][]const u8{ "a.zig", ".hidden.zig", "cache/x.zig", "nested/cache/y.zig", "nested/keep.txt" }) |path| {
        try ctx.write(path, "needle\n");
    }
    try t.expectClean(try ctx.cli(&.{ "--files", "--sort", "path" }), 0, "nested/keep.txt\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "-g", "*.zig", "--sort", "path" }), 0, ".hidden.zig\na.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "cache", "-g", "*.zig" }), 0, "cache/x.zig\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "-g", "*.zig", "--no-ignore", "--sort", "path" }), 0, ".hidden.zig\na.zig\ncache/x.zig\nnested/cache/y.zig\n");
}

test "excluded directories are pruned before attempting to read them" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("tree/blocked/file.txt", "needle\n");
    try ctx.write("tree/visible.txt", "needle\n");
    var blocked = try ctx.temp.dir.openDir(t.io, "tree/blocked", .{ .iterate = true });
    defer blocked.close(t.io);
    try blocked.setPermissions(t.io, .fromMode(0));
    defer blocked.setPermissions(t.io, .fromMode(0o755)) catch {};
    try t.expectClean(try ctx.cli(&.{ "--files", "tree", "-g", "!**/blocked", "--sort", "path" }), 0, "tree/visible.txt\n");
    try ctx.write(".gitignore", "blocked/\n");
    try t.expectClean(try ctx.cli(&.{ "--files", "tree" }), 0, "tree/visible.txt\n");
    try t.expectClean(try ctx.cli(&.{ "needle", "tree" }), 0, "tree/visible.txt:needle\n");
}

test "missing input paths retain valid output and report error status" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("input.txt", "needle\n");
    for ([_][]const []const u8{
        &.{ "-n", "needle", "missing", "input.txt" },
        &.{ "-n", "needle", "input.txt", "missing" },
    }) |args| {
        const result = try ctx.cli(args);
        try t.expect(result, 2, "input.txt:1:needle\n");
        try testing.expect(std.mem.indexOf(u8, result.stderr, "missing") != null);
    }
    const listed = try ctx.cli(&.{ "--files", "missing", "input.txt" });
    try t.expect(listed, 2, "input.txt\n");
    try testing.expect(std.mem.indexOf(u8, listed.stderr, "missing") != null);
}

test "closed output pipes terminate quietly during writing and final flush" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    var large: std.Io.Writer.Allocating = .init(ctx.allocator());
    defer large.deinit();
    for (0..1_000) |_| try large.writer.writeAll("needle padding ");
    try large.writer.writeByte('\n');
    try ctx.write("large.txt", large.written());
    for ([_][]const []const u8{ &.{ "--files", "large.txt" }, &.{ "needle", "large.txt" } }) |args| {
        const errors = try ctx.temp.dir.createFile(t.io, "stderr", .{});
        defer errors.close(t.io);
        var spawn = try ctx.spawnOptions(t.options.binary, args);
        spawn.stdout = .pipe;
        spawn.stderr = .{ .file = errors };
        var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
        defer child.deinit();
        child.stdout.?.close(t.io);
        child.stdout = null;
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(5_000));
        try testing.expectEqualStrings("", try ctx.read("stderr"));
    }
}

test "session extraction pattern accepts POSIX ASCII classes" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const pattern = "local-state/validations[^\"[:space:]]*(compiler-combined-Debug-v531|combined-native-v536)[^\"[:space:]]*";
    const first = "local-state/validations/batch/compiler-combined-Debug-v531/z_llvm";
    const second = "local-state/validations/combined-native-v536/notes";
    try t.expectClean(try ctx.cliInput(&.{ "-o", pattern }, "\"" ++ first ++ "\"\n" ++ second ++ "\tother\n"), 0, first ++ "\n" ++ second ++ "\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[[:space:]]+" }, "a \tb\rc\x0bd\x0ce\n\xc2\xa0"), 0, " \t\n\\x0D\n\\x0B\n\\x0C\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[^[:space:]]+" }, "a \tb\n\xc2\xa0"), 0, "a\nb\n\xc2\xa0\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[^x]+" }, "a\nb\n"), 0, "a\nb\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[[:alpha:]][[:digit:]]+[[:punct:]]" }, "a123! \xc3\xa9123!"), 0, "a123!\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[[:word:]&&[^[:digit:]]]+" }, "abc_123!"), 0, "abc_\n");
    try t.expectClean(try ctx.cliInput(&.{ "-U", "-o", "a[[:space:]]b" }, "a\nb\n"), 0, "a\nb\n");
    try t.expectClean(try ctx.cliInput(&.{ "-F", "[[:space:]]" }, "literal [[:space:]]\n"), 0, "literal [[:space:]]\n");
    try t.expectClean(try ctx.cliInput(&.{ "-o", "[^^][:space:]" }, "a:"), 0, "a:\n");
    try t.expectClean(try ctx.cliInput(&.{"\\[\\[:space:\\]\\]"}, "literal [[:space:]]\n"), 0, "literal [[:space:]]\n");
}
