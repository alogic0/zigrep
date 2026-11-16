const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

test {
    _ = @import("word_boundary_scaling_tests.zig");
    _ = @import("rg_compat_tests.zig");
    _ = @import("stdin_tests.zig");
    _ = @import("class_punctuation_tests.zig");
    _ = @import("output_scaling_tests.zig");
    _ = @import("max_depth_tests.zig");
    _ = @import("fixed_pattern_tests.zig");
    _ = @import("raw_byte_planner_tests.zig");
    _ = @import("max_count_context_tests.zig");
    _ = @import("max_columns_tests.zig");
    _ = @import("whole_line_tests.zig");
    _ = @import("worktree_ignore_tests.zig");
}

test "built CLI reports its release version and exit statuses" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try t.expectClean(try ctx.cli(&.{"--version"}), 0, "zigrep " ++ t.options.app_version ++ "\n");
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "missing" }, "plain\n"), 1, "");
    const invalid = try ctx.cli(&.{"--not-a-real-option"});
    try t.expect(invalid, 2, "");
    try testing.expect(invalid.stderr.len != 0);
}

test "built CLI reads a real stdin pipe through EOF" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const output = try t.files.createLog(t.io, .{ .path = try ctx.path("stdout") });
    defer output.close(t.io);
    const errors = try t.files.createLog(t.io, .{ .path = try ctx.path("stderr") });
    defer errors.close(t.io);
    var spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "needle" });
    spawn.stdin = .pipe;
    spawn.stdout = .{ .file = output };
    spawn.stderr = .{ .file = errors };
    var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
    defer child.deinit();
    var buffer: [128]u8 = undefined;
    var writer = t.process.PipeWriter.init(child.stdin.?, t.io, &buffer);
    try writer.interface.writeAll("plain\nneedle pipe\n");
    try writer.interface.flush();
    child.closeStdin();
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, try child.wait(30_000));
    try testing.expectEqualStrings("needle pipe\n", try ctx.read("stdout"));
    try testing.expectEqualStrings("", try ctx.read("stderr"));
}

test "built CLI supports mapped buffered and redirected file input" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "needle one\nplain\n");
    for ([_][]const u8{ "--mmap", "--buffered" }) |mode| {
        try t.expectClean(try ctx.cli(&.{ "--no-config", mode, "needle", "one.txt" }), 0, "needle one\n");
    }
    try t.expectClean(try ctx.cliInput(&.{ "--no-config", "needle" }, "needle one\nplain\n"), 0, "needle one\n");
}

test "built CLI resolves environment explicit and disabled config" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("two.txt", "NEEDLE two\nneedle three\n");
    try ctx.write("config", "--ignore-case\n--count\n");
    try ctx.env.put("ZIGREP_CONFIG_PATH", try ctx.path("config"));
    try t.expectClean(try ctx.cli(&.{ "needle", "two.txt" }), 0, "2\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "needle", "two.txt" }), 0, "needle three\n");
    _ = ctx.env.swapRemove("ZIGREP_CONFIG_PATH");
    try t.expectClean(try ctx.cli(&.{ "--config-path", "config", "needle", "two.txt" }), 0, "2\n");
}

test "built CLI decompresses gzip and launches a native preprocessor" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const gzip_hello = [_]u8{
        0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x03,
        0xf3, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0x28, 0xcf, 0x2f, 0xca,
        0x49, 0xe1, 0x02, 0x00, 0xd5, 0xe0, 0x39, 0xb7, 0x0c, 0x00,
        0x00, 0x00,
    };
    try ctx.write("compressed.gz", &gzip_hello);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-z", "Hello", "compressed.gz" }), 0, "Hello world\n");
    try ctx.write("one.txt", "original\n");
    const preprocessor = try std.fmt.allocPrint(ctx.allocator(), "{s} preprocess", .{try ctx.executable(t.options.fixture)});
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--pre", preprocessor, "needle", "one.txt" }), 0, "needle transformed\n");
}

test "built CLI keeps parallel output deterministic and relative ignores effective" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for (0..12) |i| {
        try ctx.write(try std.fmt.allocPrint(ctx.allocator(), "corpus/{d:0>2}.txt", .{i}), try std.fmt.allocPrint(ctx.allocator(), "needle {d}\n", .{i}));
    }
    const sequential = try ctx.cli(&.{ "--no-config", "-j", "1", "needle", "corpus" });
    try t.expectClean(sequential, 0, null);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-j", "4", "needle", "corpus" }), 0, sequential.stdout);
    try testing.expectEqual(@as(usize, 12), std.mem.count(u8, sequential.stdout, "\n"));
    try ctx.write("corpus/.gitignore", "00.txt\n");
    const ignored = try ctx.cli(&.{ "--no-config", "-j", "4", "needle", "corpus" });
    try t.expectClean(ignored, 0, null);
    try testing.expectEqual(@as(usize, 11), std.mem.count(u8, ignored.stdout, "\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, ignored.stdout, 1, "corpus/00.txt:"));
}

test "built CLI preserves appended stdout and combined stdout stderr" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("one.txt", "needle one\n");
    try ctx.write("output", "prefix\n");
    const output = try t.files.createLog(t.io, .{ .path = try ctx.path("output"), .truncate = false });
    defer output.close(t.io);
    const errors = try t.files.createLog(t.io, .{ .path = try ctx.path("errors") });
    defer errors.close(t.io);
    var spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "needle", "one.txt" });
    spawn.stdout = .{ .file = output };
    spawn.stderr = .{ .file = errors };
    try testing.expect((try t.command.run(ctx.allocator(), t.io, .{ .spawn = spawn })).success());
    try testing.expectEqualStrings("prefix\nneedle one\n", try ctx.read("output"));
    try testing.expectEqualStrings("", try ctx.read("errors"));

    const combined = try t.files.createLog(t.io, .{ .path = try ctx.path("combined") });
    defer combined.close(t.io);
    spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "--stats", "needle", "one.txt" });
    spawn.stdout = .{ .file = combined };
    spawn.stderr = .{ .file = combined };
    try testing.expect((try t.command.run(ctx.allocator(), t.io, .{ .spawn = spawn })).success());
    const bytes = try ctx.read("combined");
    try testing.expect(std.mem.startsWith(u8, bytes, "needle one\n"));
    try testing.expect(std.mem.containsAtLeast(u8, bytes, 1, "1 files searched"));
}

test "built CLI emits ordered valid JSON events" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const result = try ctx.cliInput(&.{ "--no-config", "--json", "needle" }, "needle json\n");
    try t.expectClean(result, 0, null);
    var lines = std.mem.tokenizeScalar(u8, result.stdout, '\n');
    for ([_][]const u8{ "begin", "match", "end", "summary" }) |event| {
        const parsed = try t.json.parse(ctx.allocator(), lines.next() orelse return error.MissingEvent);
        defer parsed.deinit();
        try testing.expectEqualStrings(event, try t.json.textField(parsed.value, "type"));
    }
    try testing.expectEqual(null, lines.next());
}

test "built CLI serializes concurrent warnings without losing lines" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for (0..32) |i| try ctx.write(try std.fmt.allocPrint(ctx.allocator(), "warnings/{d:0>2}.gz", .{i}), "\x1f\x8bnot gzip");
    const result = try ctx.cli(&.{ "--no-config", "-z", "-j", "4", "needle", "warnings" });
    try t.expect(result, 1, "");
    var lines = std.mem.tokenizeScalar(u8, result.stderr, '\n');
    var count: usize = 0;
    while (lines.next()) |line| : (count += 1) {
        try testing.expect(std.mem.startsWith(u8, line, "warning: skipping warnings/"));
        try testing.expect(std.mem.endsWith(u8, line, ": invalid compressed input"));
    }
    try testing.expectEqual(@as(usize, 32), count);
}
