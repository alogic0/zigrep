const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

test "explicit stdin uses normal reporting and status policies" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cliInput(&.{ "-n", "alpha", "-" }, "alpha\n"), 0, "1:alpha\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "--heading", "alpha" }, "alpha\n"), 0, "1:alpha\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "--heading", "alpha", "-" }, "alpha\n"), 0, "1:alpha\n");
    try t.expectClean(try ctx.cliInput(&.{ "-nC1", "alpha", "-" }, "before\nalpha\nafter\n"), 0, "1-before\n2:alpha\n3-after\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "missing", "-" }, "alpha\n"), 1, "");
    try t.expectClean(try ctx.cliInput(&.{ "-no", "a*", "-" }, "a\n"), 0, "1:a\n");
    try t.expectClean(try ctx.cliInput(&.{ "-c", "alpha", "-" }, "alpha\nalpha\n"), 0, "2\n");
    try t.expectClean(try ctx.cliInput(&.{ "-Hn", "alpha", "-" }, "alpha\n"), 0, "stdin:1:alpha\n");
    try t.expectClean(try ctx.cliInput(&.{ "-l", "--null", "alpha", "-" }, "alpha\n"), 0, "stdin\x00");
    try t.expectClean(try ctx.cliInput(&.{ "--files-without-match", "missing", "-" }, "alpha\n"), 0, "stdin\n");
    try t.expectClean(try ctx.cliInput(&.{ "-q", "alpha", "-" }, "alpha\n"), 0, "");
    try t.expectClean(try ctx.cliInput(&.{ "-q", "missing", "-" }, "alpha\n"), 1, "");
}

test "mixed inputs follow operand order and consume stdin once" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "alpha file\n");
    try ctx.write("-", "alpha literal\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "alpha", "-", "one.txt", "-" }, "alpha pipe\n"), 0, "stdin:1:alpha pipe\none.txt:1:alpha file\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "alpha", "one.txt", "-" }, "alpha pipe\n"), 0, "one.txt:1:alpha file\nstdin:1:alpha pipe\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "alpha", "-", "-" }, "alpha pipe\n"), 0, "stdin:1:alpha pipe\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "alpha", "./-" }, "alpha pipe\n"), 0, "1:alpha literal\n");
    try t.expectClean(try ctx.cliInput(&.{ "-c", "alpha", "-", "one.txt" }, "alpha pipe\nalpha again\n"), 0, "stdin:2\none.txt:1\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "--no-filename", "alpha", "-", "one.txt" }, "alpha pipe\n"), 0, "1:alpha pipe\n1:alpha file\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "--heading", "alpha", "-", "one.txt" }, "alpha pipe\n"), 0, "stdin\n1:alpha pipe\n\none.txt\n1:alpha file\n");
    const missing = try ctx.cliInput(&.{ "-n", "alpha", "absent", "-", "one.txt" }, "alpha pipe\n");
    try t.expect(missing, 2, "stdin:1:alpha pipe\none.txt:1:alpha file\n");
    try testing.expect(std.mem.indexOf(u8, missing.stderr, "absent") != null);
}

test "stdin used for pattern data is exhausted for explicit search operands" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "alpha file\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-f", "-", "-" }, "alpha\n"), 1, "");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-f", "-", "-", "one.txt", "-" }, "alpha\n"), 0, "one.txt:1:alpha file\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-f", "-", "-f", "-", "one.txt" }, "alpha\n"), 0, "1:alpha file\n");
    try ctx.write("patterns", "alpha\n");
    try t.expectClean(try ctx.cliInput(&.{ "-n", "-f", "patterns", "-" }, "alpha pipe\n"), 0, "1:alpha pipe\n");
}

test "mixed JSON inputs have ordered events and one combined summary" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "alpha file\n");
    const result = try ctx.cliInput(&.{ "--json", "alpha", "-", "one.txt", "-" }, "alpha pipe\n");
    try t.expectClean(result, 0, null);
    var lines = std.mem.tokenizeScalar(u8, result.stdout, '\n');
    for ([_][]const u8{ "begin", "match", "end", "begin", "match", "end", "summary" }, 0..) |kind, index| {
        const line = lines.next() orelse return error.TestExpectedEqual;
        const parsed = try std.json.parseFromSlice(std.json.Value, ctx.allocator(), line, .{});
        try testing.expectEqualStrings(kind, parsed.value.object.get("type").?.string);
        const data = parsed.value.object.get("data").?;
        if (index < 6) {
            try testing.expectEqualStrings(if (index < 3) "<stdin>" else "one.txt", data.object.get("path").?.object.get("text").?.string);
        } else {
            const stats = data.object.get("stats").?.object;
            try testing.expectEqual(@as(i64, 2), stats.get("searches").?.integer);
            try testing.expectEqual(@as(i64, 2), stats.get("matched_lines").?.integer);
        }
    }
    try testing.expect(lines.next() == null);
    const stats = try ctx.cliInput(&.{ "--stats", "alpha", "-", "one.txt" }, "alpha pipe\n");
    try t.expect(stats, 0, "stdin:alpha pipe\none.txt:alpha file\n");
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, stats.stderr, "2 files searched"));
}

test "explicit stdin works with a real pipe and does not affect unrelated commands" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "alpha file\n");
    const cases = [_]struct { args: []const []const u8, code: u8, output: []const u8 }{
        .{ .args = &.{ "-n", "alpha", "-" }, .code = 0, .output = "1:alpha pipe\n" },
        .{ .args = &.{ "-n", "alpha", "one.txt", "-" }, .code = 0, .output = "one.txt:1:alpha file\nstdin:1:alpha pipe\n" },
        .{ .args = &.{ "-n", "missing", "-" }, .code = 1, .output = "" },
    };
    for (cases) |case| {
        const output = try t.files.createLog(t.io, .{ .path = try ctx.path("stdout") });
        defer output.close(t.io);
        const errors = try t.files.createLog(t.io, .{ .path = try ctx.path("stderr") });
        defer errors.close(t.io);
        var spawn = try ctx.spawnOptions(t.options.binary, case.args);
        spawn.stdin = .pipe;
        spawn.stdout = .{ .file = output };
        spawn.stderr = .{ .file = errors };
        var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
        defer child.deinit();
        var buffer: [128]u8 = undefined;
        var writer = t.process.PipeWriter.init(child.stdin.?, t.io, &buffer);
        try writer.interface.writeAll("alpha pipe\n");
        try writer.interface.flush();
        child.closeStdin();
        try testing.expectEqual(std.process.Child.Term{ .exited = case.code }, try child.wait(5_000));
        try testing.expectEqualStrings(case.output, try ctx.read("stdout"));
        try testing.expectEqualStrings("", try ctx.read("stderr"));
    }
    for ([_][]const []const u8{ &.{ "alpha", "one.txt" }, &.{ "--files", "one.txt" }, &.{"--help"}, &.{"--version"} }) |args| {
        var spawn = try ctx.spawnOptions(t.options.binary, args);
        spawn.stdin = .pipe;
        var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
        defer child.deinit();
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(5_000));
    }
}

test "omitted path distinguishes piped or redirected stdin from /dev/null and explicit dash" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("cwd.txt", "alpha from cwd\n");

    const help = try ctx.cli(&.{"--help"});
    try t.expectClean(help, 0, null);
    try testing.expect(std.mem.containsAtLeast(u8, help.stdout, 1, "piped/redirected stdin"));
    try testing.expect(std.mem.containsAtLeast(u8, help.stdout, 1, "terminal or /dev/null"));
    try testing.expect(std.mem.containsAtLeast(u8, help.stdout, 1, "use PATH \"-\" to force stdin"));

    // /dev/null stdin (both process runner .ignore and explicit /dev/null fd) with omitted PATH searches ".".
    try t.expectClean(try ctx.cli(&.{ "--no-config", "alpha" }), 0, "cwd.txt:alpha from cwd\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "nonexistent" }), 1, "");
    {
        const dev_null = try std.Io.Dir.openFileAbsolute(t.io, "/dev/null", .{});
        defer dev_null.close(t.io);
        var spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "alpha" });
        spawn.stdin = .{ .file = dev_null };
        try t.expectClean(try t.process.run(ctx.allocator(), t.io, .{ .spawn = spawn }), 0, "cwd.txt:alpha from cwd\n");

        // Explicit "-" forces reading stdin even when /dev/null is attached.
        var explicit_dash = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "alpha", "-" });
        explicit_dash.stdin = .{ .file = dev_null };
        try t.expectClean(try t.process.run(ctx.allocator(), t.io, .{ .spawn = explicit_dash }), 1, "");

        // Explicit "-" combined with a path searches empty /dev/null stdin plus the named file.
        var mixed_dash = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "-n", "alpha", "-", "cwd.txt" });
        mixed_dash.stdin = .{ .file = dev_null };
        try t.expectClean(try t.process.run(ctx.allocator(), t.io, .{ .spawn = mixed_dash }), 0, "cwd.txt:1:alpha from cwd\n");
    }

    // Real pipe stdin with omitted PATH searches stdin rather than ".".
    {
        const output = try t.files.createLog(t.io, .{ .path = try ctx.path(".pipe_stdout") });
        defer output.close(t.io);
        const errors = try t.files.createLog(t.io, .{ .path = try ctx.path(".pipe_stderr") });
        defer errors.close(t.io);
        var spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "alpha" });
        spawn.stdin = .pipe;
        spawn.stdout = .{ .file = output };
        spawn.stderr = .{ .file = errors };
        var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
        defer child.deinit();
        var buffer: [128]u8 = undefined;
        var writer = t.process.PipeWriter.init(child.stdin.?, t.io, &buffer);
        try writer.interface.writeAll("alpha from pipe\nbeta\n");
        try writer.interface.flush();
        child.closeStdin();
        try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(5_000));
        try testing.expectEqualStrings("alpha from pipe\n", try ctx.read(".pipe_stdout"));
        try testing.expectEqualStrings("", try ctx.read(".pipe_stderr"));
    }

    // Redirected file stdin with omitted PATH searches stdin rather than ".".
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "alpha" }, "alpha from redirect\nbeta\n"), 0, "alpha from redirect\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "alpha" }, "beta only\n"), 1, "");
}
