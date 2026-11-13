//! Depth counts every entry relative to each explicit root, as in ripgrep.
const std = @import("std");
const t = @import("test_context.zig");

fn writeTree(ctx: *t.Context, root: []const u8) !void {
    for ([_][]const u8{ "top.txt", "a/child.txt", "a/b/grandchild.txt" }) |path| {
        try ctx.write(try std.fs.path.join(ctx.allocator(), &.{ root, path }), "needle\n");
    }
}

test "max depth bounds files and ordinary search at zero one and two" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try writeTree(&ctx, "tree");

    for ([_]struct { depth: []const u8, code: u8, files: []const u8, search: []const u8 }{
        .{ .depth = "0", .code = 1, .files = "", .search = "" },
        .{ .depth = "1", .code = 0, .files = "tree/top.txt\n", .search = "tree/top.txt:1:needle\n" },
        .{ .depth = "2", .code = 0, .files = "tree/a/child.txt\ntree/top.txt\n", .search = "tree/a/child.txt:1:needle\ntree/top.txt:1:needle\n" },
    }) |case| {
        try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--no-ignore", "--hidden", "--sort", "path", "--max-depth", case.depth, "tree" }), case.code, case.files);
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--no-ignore", "--hidden", "--sort", "path", "--max-depth", case.depth, "needle", "tree" }), case.code, case.search);
    }
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--max-depth", "0", "tree" }), 1, "");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--max-depth", "1", "tree" }), 0, "tree/top.txt\n");
}

test "max depth resets for multiple roots and accepts explicit files at zero" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try writeTree(&ctx, "tree");
    try writeTree(&ctx, "other");
    try ctx.write("chosen/deep/file.txt", "needle\n");

    for ([_]struct { depth: []const u8, files: []const u8, search: []const u8 }{
        .{ .depth = "0", .files = "chosen/deep/file.txt\n", .search = "chosen/deep/file.txt:1:needle\n" },
        .{ .depth = "1", .files = "tree/top.txt\nother/a/child.txt\nchosen/deep/file.txt\n", .search = "tree/top.txt:1:needle\nother/a/child.txt:1:needle\nchosen/deep/file.txt:1:needle\n" },
        .{ .depth = "2", .files = "tree/a/child.txt\ntree/top.txt\nother/a/b/grandchild.txt\nother/a/child.txt\nchosen/deep/file.txt\n", .search = "tree/a/child.txt:1:needle\ntree/top.txt:1:needle\nother/a/b/grandchild.txt:1:needle\nother/a/child.txt:1:needle\nchosen/deep/file.txt:1:needle\n" },
    }) |case| {
        const roots = [_][]const u8{ "tree", "other/a", "chosen/deep/file.txt" };
        try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--no-ignore", "--hidden", "--sort", "path", "--max-depth", case.depth, roots[0], roots[1], roots[2] }), 0, case.files);
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--no-ignore", "--hidden", "--sort", "path", "--max-depth", case.depth, "needle", roots[0], roots[1], roots[2] }), 0, case.search);
    }
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--max-depth", "0", "tree/a/b/grandchild.txt" }), 0, "tree/a/b/grandchild.txt\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--max-depth", "0", "needle", "tree/a/b/grandchild.txt" }), 0, "needle\n");
}

test "max depth bounds followed files and directory roots" {
    switch (@import("builtin").os.tag) {
        .windows, .wasi => return error.SkipZigTest,
        else => {},
    }
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("target/file.txt", "needle\n");
    try ctx.temp.dir.createDirPath(t.io, "links/a");
    try ctx.temp.dir.symLink(t.io, "../target/file.txt", "links/top.txt", .{});
    try ctx.temp.dir.symLink(t.io, "../../target/file.txt", "links/a/child.txt", .{});
    try ctx.temp.dir.symLink(t.io, "../target", "links/nested-dir", .{ .is_directory = true });
    try ctx.temp.dir.symLink(t.io, "links", "root-link", .{ .is_directory = true });

    for ([_]struct { depth: []const u8, code: u8, files: []const u8, search: []const u8 }{
        .{ .depth = "0", .code = 1, .files = "", .search = "" },
        .{ .depth = "1", .code = 0, .files = "root-link/top.txt\n", .search = "root-link/top.txt:1:needle\n" },
        .{ .depth = "2", .code = 0, .files = "root-link/a/child.txt\nroot-link/nested-dir/file.txt\nroot-link/top.txt\n", .search = "root-link/a/child.txt:1:needle\nroot-link/nested-dir/file.txt:1:needle\nroot-link/top.txt:1:needle\n" },
    }) |case| {
        try t.expectClean(try ctx.cli(&.{ "--no-config", "--files", "--follow", "--no-ignore", "--sort", "path", "--max-depth", case.depth, "root-link" }), case.code, case.files);
        try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--follow", "--no-ignore", "--sort", "path", "--max-depth", case.depth, "needle", "root-link" }), case.code, case.search);
    }
}
