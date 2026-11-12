const std = @import("std");
const zigrep = @import("zigrep");
const cli_test_support = @import("cli_test_support.zig");

fn setFileTimes(dir: std.Io.Dir, sub_path: []const u8, atime_ns: i128, mtime_ns: i128) !void {
    var file = try dir.openFile(std.testing.io, sub_path, .{ .mode = .read_write });
    defer file.close(std.testing.io);
    try file.setTimestamps(std.testing.io, .{
        .access_timestamp = .{ .new = .fromNanoseconds(@intCast(atime_ns)) },
        .modify_timestamp = .{ .new = .fromNanoseconds(@intCast(mtime_ns)) },
    });
}

test "runCli preserves greedy priority through shared regex matching and replacement" {
    const testing = std.testing;
    const Case = struct {
        args: []const []const u8,
        input: []const u8,
        output: []const u8,
    };
    const cases = [_]Case{
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "-o", "a+" },
            .input = "aaa\nababa\n",
            .output = "aaa\na\na\na\n",
        },
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "-o", "(a+)" },
            .input = "aaa\nababa\n",
            .output = "aaa\na\na\na\n",
        },
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "-o", "a+?" },
            .input = "aaa\nababa\n",
            .output = "a\na\na\na\na\na\n",
        },
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "-o", "\\p{Greek}+" },
            .input = "Σσ σ\n",
            .output = "Σσ\nσ\n",
        },
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "--text", "-o", "bad:.+" },
            .input = "bad:\xffneedle\xfe\nok needle\n",
            .output = "bad:\\xFFneedle\\xFE\n",
        },
        .{
            .args = &.{ "zigrep", "--no-config", "--no-filename", "--replace", "X", "a+" },
            .input = "aaa\nababa\n",
            .output = "X\nXbXbX\n",
        },
    };
    for (cases) |case| {
        const run = try cli_test_support.runCliCapturedWithStdin(testing.allocator, case.args, case.input);
        defer run.deinit(testing.allocator);
        try testing.expectEqual(@as(u8, 0), run.exit_code);
        try testing.expectEqualStrings(case.output, run.stdout);
        try testing.expectEqualStrings("", run.stderr);
    }
}

test "runCli reports matches and skips binary files by default" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "match.txt",
        .data = "before\nneedle here\nafter\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "binary.bin",
        .data = "xx\x00needleyy",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "match.txt:needle here"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "binary.bin"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode lists filtered files without compiling a pattern" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "shown.txt",
        .data = "shown\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "ignored\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "shown.txt\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "ignored.txt"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode supports case-insensitive glob filters" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "Keep.ZIG",
        .data = "shown\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "skip.md",
        .data = "ignored\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--iglob", "*.zig", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "Keep.ZIG\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "skip.md"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode supports ascending path sort" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "b.txt",
        .data = "shown\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "a.txt",
        .data = "shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--sort", "path", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    const a_index = std.mem.indexOf(u8, run.stdout, "/a.txt\n").?;
    const b_index = std.mem.indexOf(u8, run.stdout, "/b.txt\n").?;
    try testing.expect(a_index < b_index);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files quiet respects descending path sort" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "b.txt",
        .data = "shown\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "a.txt",
        .data = "shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const miss = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--quiet", "--sortr", "path", "-g", "*.md", root_path });
    defer miss.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 1), miss.exit_code);
    try testing.expectEqualStrings("", miss.stdout);
    try testing.expectEqualStrings("", miss.stderr);

    const hit = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--quiet", "--sortr", "path", root_path });
    defer hit.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), hit.exit_code);
    try testing.expectEqualStrings("", hit.stdout);
    try testing.expectEqualStrings("", hit.stderr);
}

test "runCli files mode supports modified-time sort" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "older.txt",
        .data = "shown\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "newer.txt",
        .data = "shown\n",
    });
    try setFileTimes(tmp.dir, "older.txt", 1 * std.time.ns_per_s, 1 * std.time.ns_per_s);
    try setFileTimes(tmp.dir, "newer.txt", 2 * std.time.ns_per_s, 2 * std.time.ns_per_s);

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--sort", "modified", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    const older_index = std.mem.indexOf(u8, run.stdout, "/older.txt\n").?;
    const newer_index = std.mem.indexOf(u8, run.stdout, "/newer.txt\n").?;
    try testing.expect(older_index < newer_index);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli search supports descending accessed-time sort" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "older.txt",
        .data = "needle old\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "newer.txt",
        .data = "needle new\n",
    });
    try setFileTimes(tmp.dir, "older.txt", 1 * std.time.ns_per_s, 10 * std.time.ns_per_s);
    try setFileTimes(tmp.dir, "newer.txt", 2 * std.time.ns_per_s, 1 * std.time.ns_per_s);

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--sortr", "accessed", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    const newer_index = std.mem.indexOf(u8, run.stdout, "newer.txt:needle new").?;
    const older_index = std.mem.indexOf(u8, run.stdout, "older.txt:needle old").?;
    try testing.expect(newer_index < older_index);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli fixed-strings matches literal regex metacharacters" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.zig",
        .data = "const x = @import(\"search/root.zig\");\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "-F",
        "-e",
        "@import(\"search/root.zig\")",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.zig:const x = @import(\"search/root.zig\");"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli repeated explicit patterns match any branch" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "foo here\nbar there\nbaz only\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "-e",
        "foo",
        "-e",
        "bar",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:foo here"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:bar there"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "baz only"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli explicit patterns can begin with a dash" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "-dash here\nplain text\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "-e",
        "-dash",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:-dash here"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "plain text"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli repeated fixed-string explicit patterns escape each branch independently" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "a.b\n[x]\naxb\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "-F",
        "-e",
        "a.b",
        "-e",
        "[x]",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:a.b"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:[x]"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:axb"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli repeated fixed-string explicit patterns handle import literals and dash-prefixed literals" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "@import(\"search/root.zig\")\n" ++
            "-dash literal\n" ++
            "@import(\"search/other.zig\")\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "-F",
        "-e",
        "@import(\"search/root.zig\")",
        "-e",
        "-dash",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:@import(\"search/root.zig\")"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:-dash literal"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "@import(\"search/other.zig\")"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli treats stats as a no-op in files mode" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "shown.txt",
        .data = "shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--stats", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "shown.txt\n"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode supports glob filters" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "main.zig",
        .data = "const x = 1;\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "README.md",
        .data = "# readme\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "-g", "*.zig", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "main.zig\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "README.md"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode supports type filters" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "main.zig",
        .data = "const x = 1;\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "README.md",
        .data = "# readme\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "-t", "zig", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "main.zig\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "README.md"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli treats stats as a no-op in files-with-matches mode" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "needle\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--stats", "-l", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt\n"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli honors root gitignore by default" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "needle hidden\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "shown.txt",
        .data = "needle shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "ignored.txt"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "shown.txt:needle shown"));
}

test "runCli no-ignore-vcs bypasses root gitignore" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "needle hidden\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--no-ignore-vcs", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "ignored.txt:needle hidden"));
}

test "runCli no-ignore-parent bypasses parent gitignore" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "sub");
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "sub/ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sub/ignored.txt",
        .data = "needle hidden\n",
    });

    const sub_path = try tmp.dir.realPathFileAlloc(std.testing.io, "sub", testing.allocator);
    defer testing.allocator.free(sub_path);

    const default_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "needle", sub_path });
    defer default_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 1), default_run.exit_code);

    const bypass_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--no-ignore-parent", "needle", sub_path });
    defer bypass_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), bypass_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, bypass_run.stdout, 1, "ignored.txt:needle hidden"));
}

test "runCli ignore-file applies explicit ignore rules" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "custom.ignore",
        .data = "blocked.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "blocked.txt",
        .data = "needle hidden\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "shown.txt",
        .data = "needle shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    const ignore_path = try tmp.dir.realPathFileAlloc(std.testing.io, "custom.ignore", testing.allocator);
    defer testing.allocator.free(ignore_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-file", ignore_path, "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "blocked.txt"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "shown.txt:needle shown"));
}

test "runCli no-ignore bypasses all ignore filtering" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "custom.ignore",
        .data = "blocked.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "needle ignored\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "blocked.txt",
        .data = "needle blocked\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    const ignore_path = try tmp.dir.realPathFileAlloc(std.testing.io, "custom.ignore", testing.allocator);
    defer testing.allocator.free(ignore_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--no-ignore", "--ignore-file", ignore_path, "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "ignored.txt:needle ignored"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "blocked.txt:needle blocked"));
}

test "runCli unrestricted mode widens filtering progressively" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "needle ignored\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".hidden.txt",
        .data = "needle hidden\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "binary.bin",
        .data = "xx\x00needleyy",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const one_u = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "-u", "needle", root_path });
    defer one_u.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), one_u.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, one_u.stdout, 1, "ignored.txt:needle ignored"));
    try testing.expect(!std.mem.containsAtLeast(u8, one_u.stdout, 1, ".hidden.txt"));
    try testing.expect(!std.mem.containsAtLeast(u8, one_u.stdout, 1, "binary.bin"));

    const two_u = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "-uu", "needle", root_path });
    defer two_u.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), two_u.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, two_u.stdout, 1, "ignored.txt:needle ignored"));
    try testing.expect(std.mem.containsAtLeast(u8, two_u.stdout, 1, ".hidden.txt:needle hidden"));
    try testing.expect(!std.mem.containsAtLeast(u8, two_u.stdout, 1, "binary.bin"));

    const three_u = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "-uuu", "needle", root_path });
    defer three_u.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), three_u.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, three_u.stdout, 1, "ignored.txt:needle ignored"));
    try testing.expect(std.mem.containsAtLeast(u8, three_u.stdout, 1, ".hidden.txt:needle hidden"));
    try testing.expect(std.mem.containsAtLeast(u8, three_u.stdout, 1, "binary.bin"));
}

test "runCli files mode honors unrestricted filtering changes" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".gitignore",
        .data = "ignored.txt\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "ignored.txt",
        .data = "ignored\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = ".hidden.txt",
        .data = "hidden\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const one_u = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "-u", root_path });
    defer one_u.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), one_u.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, one_u.stdout, 1, "ignored.txt\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, one_u.stdout, 1, ".hidden.txt"));

    const two_u = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "-uu", root_path });
    defer two_u.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), two_u.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, two_u.stdout, 1, "ignored.txt\n"));
    try testing.expect(std.mem.containsAtLeast(u8, two_u.stdout, 1, ".hidden.txt\n"));
}

test "runCli quiet suppresses search output and returns match status" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "needle one\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const hit = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--quiet", "needle", root_path });
    defer hit.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), hit.exit_code);
    try testing.expectEqualStrings("", hit.stdout);
    try testing.expectEqualStrings("", hit.stderr);

    const miss = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--quiet", "absent", root_path });
    defer miss.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 1), miss.exit_code);
    try testing.expectEqualStrings("", miss.stdout);
    try testing.expectEqualStrings("", miss.stderr);
}

test "runCli files quiet suppresses output and returns candidate-file status" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "shown.txt",
        .data = "shown\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const hit = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--quiet", root_path });
    defer hit.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), hit.exit_code);
    try testing.expectEqualStrings("", hit.stdout);
    try testing.expectEqualStrings("", hit.stderr);

    const miss = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--files", "--quiet", "-g", "*.zig", root_path });
    defer miss.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 1), miss.exit_code);
    try testing.expectEqualStrings("", miss.stdout);
    try testing.expectEqualStrings("", miss.stderr);
}

test "runCli searches piped stdin when no explicit path is given" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "needle" },
        "before\nneedle here\nafter\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("needle here\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli stdin count omits filename by default" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "--count", "needle" },
        "needle one\nskip\nneedle two\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("2\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli stdin files-with-matches uses stdin path label" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "-l", "needle" },
        "needle one\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("stdin\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli stdin json uses ripgrep stdin path label" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "--json", "needle" },
        "needle one\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "\"type\":\"begin\""));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "\"path\":{\"text\":\"<stdin>\"}"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "\"type\":\"summary\""));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli stdin json count falls back to text count output" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "--json", "--count", "needle" },
        "needle one\nneedle two\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("2\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli stdin only-matching omits filename prefix by default" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(
        testing.allocator,
        &.{ "zigrep", "--only-matching", "needle" },
        "xxneedle\nneedle tail\n",
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("needle\nneedle\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli files mode ignores piped content with no explicit path" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCapturedWithStdin(testing.allocator, &.{ "zigrep", "--files", "-g", "build.zig" }, "ignored\n");
    defer run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.endsWith(u8, run.stdout, "build.zig\n"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli ignore-case matches differing literal case" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "Needle one\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Needle one"));
}

test "runCli ignore-case matches Unicode literal folding cases" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "ς\n" ++
            "ÉCLAIR\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const sigma_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "Σ", root_path });
    defer sigma_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), sigma_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, sigma_run.stdout, 1, "sample.txt:ς"));

    const accented_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "éclair", root_path });
    defer accented_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), accented_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, accented_run.stdout, 1, "sample.txt:ÉCLAIR"));
}

test "runCli ignore-case matches Unicode class folding cases" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "ςσσ\n" ++
            "Éé\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const sigma_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "[Σ]+", root_path });
    defer sigma_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), sigma_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, sigma_run.stdout, 1, "sample.txt:ςσσ"));

    const accented_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "[é]+", root_path });
    defer accented_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), accented_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, accented_run.stdout, 1, "sample.txt:Éé"));
}

test "runCli ignore-case folds case-related Unicode properties" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "É\n" ++
            "ς\n" ++
            "中\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "other.txt",
        .data = "中\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const lower_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "\\p{Lowercase}+", root_path });
    defer lower_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), lower_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, lower_run.stdout, 1, "sample.txt:É"));
    try testing.expect(std.mem.containsAtLeast(u8, lower_run.stdout, 1, "sample.txt:ς"));

    const class_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "[\\p{Uppercase}]+", root_path });
    defer class_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), class_run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, class_run.stdout, 1, "sample.txt:É"));
    try testing.expect(std.mem.containsAtLeast(u8, class_run.stdout, 1, "sample.txt:ς"));

    const other_path = try tmp.dir.realPathFileAlloc(std.testing.io, "other.txt", testing.allocator);
    defer testing.allocator.free(other_path);

    const negated_run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--ignore-case", "\\P{Lowercase}+", other_path });
    defer negated_run.deinit(testing.allocator);
    try testing.expectEqual(@as(u8, 0), negated_run.exit_code);
    try testing.expectEqualStrings("中\n", negated_run.stdout);
}

test "runCli accepts universal Unicode case-insensitive range" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "A\nΣ\n😀\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(
        testing.allocator,
        &.{ "zigrep", "--ignore-case", "[\u{0000}-\u{10FFFF}]", root_path },
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:A"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Σ"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:😀"));
}

test "runCli accepts broad folded BMP case-insensitive range" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "A\nΣ\n😀\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(
        testing.allocator,
        &.{ "zigrep", "--ignore-case", "[\u{0000}-\u{FFFF}]", root_path },
    );
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:A"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Σ"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:😀"));
}

test "runCli smart-case keeps uppercase patterns case-sensitive" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "needle lower\nNeedle upper\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--smart-case", "Needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:needle lower"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Needle upper"));
}

test "runCli smart-case uses ignore-case for lowercase patterns" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "Needle one\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--smart-case", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Needle one"));
}

test "runCli smart-case keeps uppercase Unicode patterns case-sensitive" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "жар lower\nЖар upper\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--smart-case", "Жар", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:жар lower"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:Жар upper"));
}

test "runCli smart-case uses ignore-case for titlecase Unicode patterns" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "ǆar lower\nǅar title\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--smart-case", "ǅar", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:ǆar lower"));
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:ǅar title"));
}

test "runCli returns 1 when nothing matches" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "hello world\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "needle", root_path });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 1), run.exit_code);
    try testing.expectEqualStrings("", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli prints version and exits successfully" {
    const testing = std.testing;

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{ "zigrep", "--version" });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expectEqualStrings("zigrep " ++ zigrep.app_version ++ "\n", run.stdout);
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli config file prepends default flags" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "zigrep.conf",
        .data = "--count\n" ++
            "--ignore-case\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "Needle one\n" ++
            "needle two\n" ++
            "miss\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    const config_path = try std.fs.path.join(testing.allocator, &.{ root_path, "zigrep.conf" });
    defer testing.allocator.free(config_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "--config-path",
        config_path,
        "needle",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:2\n"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli command-line flags override config defaults" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "zigrep.conf",
        .data = "--count\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "needle one\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    const config_path = try std.fs.path.join(testing.allocator, &.{ root_path, "zigrep.conf" });
    defer testing.allocator.free(config_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "--config-path",
        config_path,
        "--files-with-matches",
        "needle",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt\n"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:1\n"));
    try testing.expectEqualStrings("", run.stderr);
}

test "runCli no-config disables config file defaults" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "zigrep.conf",
        .data = "--count\n",
    });
    try tmp.dir.writeFile(std.testing.io, .{
        .sub_path = "sample.txt",
        .data = "needle one\n",
    });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    const config_path = try std.fs.path.join(testing.allocator, &.{ root_path, "zigrep.conf" });
    defer testing.allocator.free(config_path);

    const run = try cli_test_support.runCliCaptured(testing.allocator, &.{
        "zigrep",
        "--config-path",
        config_path,
        "--no-config",
        "needle",
        root_path,
    });
    defer run.deinit(testing.allocator);

    try testing.expectEqual(@as(u8, 0), run.exit_code);
    try testing.expect(std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:needle one"));
    try testing.expect(!std.mem.containsAtLeast(u8, run.stdout, 1, "sample.txt:1\n"));
    try testing.expectEqualStrings("", run.stderr);
}
