const std = @import("std");
const glob = @import("glob.zig");

pub const WalkOptions = struct {
    threads: usize = 0,
    /// Maximum entry depth relative to each root; explicit files have depth 0.
    max_depth: ?usize = null,
    include_hidden: bool = false,
    follow_symlinks: bool = false,
    strip_dot_prefix: bool = false,
    globs: []const glob.GlobSpec = &.{},
    glob_cwd: []const u8 = "",
    directory_filter: ?DirectoryFilter = null,
};

pub const DirectoryFilter = struct {
    context: *const anyopaque,
    allows: *const fn (*const anyopaque, []const u8) WalkError!bool,
};

pub const EntryKind = enum {
    file,
    directory,
    symlink,
    other,
};

pub const Entry = struct {
    path: []const u8,
    kind: EntryKind,
    depth: usize,
    accessed_ns: i128,
    modified_ns: i128,
    changed_ns: i128,

    pub fn deinit(self: Entry, allocator: std.mem.Allocator) void {
        allocator.free(self.path);
    }
};

pub const WalkError = error{
    OutOfMemory,
    StopWalk,
    WriteFailed,
} || std.process.CurrentPathAllocError || std.Io.Dir.OpenError || std.Io.Dir.StatFileError || std.Io.Dir.AccessError || std.Io.Dir.Iterator.Error || std.Io.Dir.RealPathFileAllocError;

// Keep the sentinel-bearing allocation in the value; hash-map keys erase it.
const VisitedDirs = std.StringHashMapUnmanaged([:0]const u8);
const NoopWarningHandler = struct {
    pub fn warn(_: @This(), _: []const u8, _: anyerror) void {}
};

pub fn collectFiles(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    options: WalkOptions,
) WalkError![]Entry {
    return collectFilesWithWarnings(io, allocator, root_path, options, NoopWarningHandler{});
}

pub fn collectFilesWithWarnings(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    options: WalkOptions,
    warning_handler: anytype,
) WalkError![]Entry {
    var files: std.ArrayList(Entry) = .empty;
    errdefer {
        for (files.items) |entry| entry.deinit(allocator);
        files.deinit(allocator);
    }

    try walk(io, allocator, root_path, options, Walker{
        .allocator = allocator,
        .context = &files,
        .visitFn = collectFileEntry,
    }, warning_handler);

    return files.toOwnedSlice(allocator);
}

pub fn walk(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    options: WalkOptions,
    visitor: anytype,
    warning_handler: anytype,
) WalkError!void {
    var visited_dirs: VisitedDirs = .empty;
    defer deinitVisitedDirs(allocator, &visited_dirs);
    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    var effective_options = options;
    effective_options.glob_cwd = cwd;

    const root_kind = try classifyPath(io, root_path);
    switch (root_kind) {
        .file => {
            const stat = try std.Io.Dir.cwd().statFile(io, root_path, .{});
            const owned = try allocator.dupe(u8, root_path);
            try visitor.visit(.{
                .path = owned,
                .kind = .file,
                .depth = 0,
                .accessed_ns = (stat.atime orelse stat.mtime).nanoseconds,
                .modified_ns = stat.mtime.nanoseconds,
                .changed_ns = stat.ctime.nanoseconds,
            });
        },
        .directory => try walkDir(io, allocator, root_path, effective_options, 0, false, &visited_dirs, visitor, warning_handler),
        .symlink => if (options.follow_symlinks) {
            try walkFollowedPath(io, allocator, root_path, effective_options, 0, false, &visited_dirs, visitor, warning_handler);
        },
        .other => {},
    }
}

const Walker = struct {
    allocator: std.mem.Allocator,
    context: *std.ArrayList(Entry),
    visitFn: *const fn (std.mem.Allocator, *std.ArrayList(Entry), Entry) WalkError!void,

    fn visit(self: Walker, entry: Entry) WalkError!void {
        try self.visitFn(self.allocator, self.context, entry);
    }
};

fn collectFileEntry(allocator: std.mem.Allocator, files: *std.ArrayList(Entry), entry: Entry) WalkError!void {
    if (entry.kind != .file) {
        entry.deinit(allocator);
        return;
    }
    try files.append(allocator, entry);
}

fn walkDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    dir_path: []const u8,
    options: WalkOptions,
    depth: usize,
    allow_warn_skip: bool,
    visited_dirs: *VisitedDirs,
    visitor: anytype,
    warning_handler: anytype,
) WalkError!void {
    // Children are one level deeper; a directory at the limit is not entered.
    if (options.max_depth) |max_depth| {
        if (depth >= max_depth) return;
    }
    if (!try rememberVisitedDir(io, allocator, visited_dirs, dir_path, allow_warn_skip, warning_handler)) return;

    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch |err| {
        if (allow_warn_skip and shouldWarnAndSkipTraversalError(err)) {
            warning_handler.warn(dir_path, err);
            return;
        }
        return err;
    };
    defer dir.close(io);

    var iter = dir.iterate();
    while (try iter.next(io)) |child| {
        const child_path = if (options.strip_dot_prefix and std.mem.eql(u8, dir_path, "."))
            try allocator.dupe(u8, child.name)
        else
            try std.fs.path.join(allocator, &.{ dir_path, child.name });
        defer allocator.free(child_path);

        const relative = glob.relativePath(options.glob_cwd, child_path);
        if (!options.include_hidden and isHidden(child.name) and !glob.explicitlyAllows(options.globs, relative)) continue;
        if (child.kind == .directory and !glob.allowsDirectory(options.globs, relative)) continue;

        const child_depth = depth + 1;
        const kind = entryKind(child.kind);

        switch (kind) {
            .file => {
                const stat = std.Io.Dir.cwd().statFile(io, child_path, .{}) catch |err| {
                    if (shouldWarnAndSkipTraversalError(err)) {
                        warning_handler.warn(child_path, err);
                        continue;
                    }
                    return err;
                };
                const owned = try allocator.dupe(u8, child_path);
                try visitor.visit(.{
                    .path = owned,
                    .kind = .file,
                    .depth = child_depth,
                    .accessed_ns = (stat.atime orelse stat.mtime).nanoseconds,
                    .modified_ns = stat.mtime.nanoseconds,
                    .changed_ns = stat.ctime.nanoseconds,
                });
            },
            .directory => {
                if (options.directory_filter) |filter| {
                    if (!try filter.allows(filter.context, child_path)) continue;
                }
                try walkDir(io, allocator, child_path, options, child_depth, true, visited_dirs, visitor, warning_handler);
            },
            .symlink => {
                if (options.follow_symlinks) {
                    try walkFollowedPath(io, allocator, child_path, options, child_depth, true, visited_dirs, visitor, warning_handler);
                }
            },
            .other => {},
        }
    }
}

fn walkFollowedPath(
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    options: WalkOptions,
    depth: usize,
    allow_warn_skip: bool,
    visited_dirs: *VisitedDirs,
    visitor: anytype,
    warning_handler: anytype,
) WalkError!void {
    const kind = classifyPath(io, path) catch |err| {
        if (allow_warn_skip and shouldWarnAndSkipTraversalError(err)) {
            warning_handler.warn(path, err);
            return;
        }
        return err;
    };
    switch (kind) {
        .file => {
            const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| {
                if (allow_warn_skip and shouldWarnAndSkipTraversalError(err)) {
                    warning_handler.warn(path, err);
                    return;
                }
                return err;
            };
            const owned = try allocator.dupe(u8, path);
            try visitor.visit(.{
                .path = owned,
                .kind = .file,
                .depth = depth,
                .accessed_ns = (stat.atime orelse stat.mtime).nanoseconds,
                .modified_ns = stat.mtime.nanoseconds,
                .changed_ns = stat.ctime.nanoseconds,
            });
        },
        .directory => {
            if (allow_warn_skip) {
                const relative = glob.relativePath(options.glob_cwd, path);
                if (!glob.allowsDirectory(options.globs, relative)) return;
                if (options.directory_filter) |filter| {
                    if (!try filter.allows(filter.context, path)) return;
                }
            }
            try walkDir(io, allocator, path, options, depth, allow_warn_skip, visited_dirs, visitor, warning_handler);
        },
        else => {},
    }
}

fn rememberVisitedDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    visited_dirs: *VisitedDirs,
    dir_path: []const u8,
    allow_warn_skip: bool,
    warning_handler: anytype,
) WalkError!bool {
    const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, dir_path, allocator) catch |err| {
        if (allow_warn_skip and shouldWarnAndSkipTraversalError(err)) {
            warning_handler.warn(dir_path, err);
            return false;
        }
        return err;
    };
    errdefer allocator.free(canonical);

    const gop = try visited_dirs.getOrPut(allocator, canonical);
    if (gop.found_existing) {
        allocator.free(canonical);
        return false;
    }
    gop.value_ptr.* = canonical;
    return true;
}

fn shouldWarnAndSkipTraversalError(err: anyerror) bool {
    return switch (err) {
        error.AccessDenied,
        error.FileNotFound,
        error.NameTooLong,
        error.NotDir,
        error.SymLinkLoop,
        => true,
        else => false,
    };
}

fn deinitVisitedDirs(allocator: std.mem.Allocator, visited_dirs: *VisitedDirs) void {
    var it = visited_dirs.valueIterator();
    while (it.next()) |path| allocator.free(path.*);
    visited_dirs.deinit(allocator);
}

fn classifyPath(io: std.Io, path: []const u8) WalkError!EntryKind {
    const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
    return switch (stat.kind) {
        .file => .file,
        .directory => .directory,
        .sym_link => .symlink,
        else => .other,
    };
}

fn entryKind(kind: std.Io.File.Kind) EntryKind {
    return switch (kind) {
        .file => .file,
        .directory => .directory,
        .sym_link => .symlink,
        else => .other,
    };
}

fn isHidden(name: []const u8) bool {
    return name.len > 0 and name[0] == '.';
}

test "walk collects files recursively" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "src/nested");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "root.txt", .data = "root" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/lib.zig", .data = "lib" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/nested/mod.zig", .data = "mod" });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const entries = try collectFiles(std.testing.io, testing.allocator, root_path, .{});
    defer {
        for (entries) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(entries);
    }

    try testing.expectEqual(@as(usize, 3), entries.len);
}

test "walk honors hidden filtering" {
    const testing = std.testing;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "src/deep");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = ".hidden", .data = "hidden" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/visible.txt", .data = "visible" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/deep/file.txt", .data = "deep" });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    const visible = try collectFiles(std.testing.io, testing.allocator, root_path, .{});
    defer {
        for (visible) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(visible);
    }

    try testing.expectEqual(@as(usize, 2), visible.len);

    const with_hidden = try collectFiles(std.testing.io, testing.allocator, root_path, .{ .include_hidden = true });
    defer {
        for (with_hidden) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(with_hidden);
    }

    try testing.expectEqual(@as(usize, 3), with_hidden.len);
}

test "walk counts files from each root and excludes entries beyond max depth" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "a/b");
    for ([_][]const u8{ "top.txt", "a/child.txt", "a/b/grandchild.txt" }) |path| {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = "" });
    }
    const root_path = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);
    for (0..4) |max_depth| {
        const entries = try collectFiles(testing.io, testing.allocator, root_path, .{ .max_depth = max_depth });
        defer {
            for (entries) |entry| entry.deinit(testing.allocator);
            testing.allocator.free(entries);
        }
        try testing.expectEqual(max_depth, entries.len);
        for (entries) |entry| try testing.expect(entry.depth > 0 and entry.depth <= max_depth);
    }
    const explicit_path = try tmp.dir.realPathFileAlloc(testing.io, "a/b/grandchild.txt", testing.allocator);
    defer testing.allocator.free(explicit_path);
    const explicit = try collectFiles(testing.io, testing.allocator, explicit_path, .{ .max_depth = 0 });
    defer {
        for (explicit) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(explicit);
    }
    try testing.expectEqual(@as(usize, 1), explicit.len);
    try testing.expectEqual(@as(usize, 0), explicit[0].depth);
    try testing.expectEqualStrings(explicit_path, explicit[0].path);
}

test "walk follow mode avoids symlink directory cycles" {
    const testing = std.testing;
    const builtin = @import("builtin");

    switch (builtin.os.tag) {
        .windows, .wasi => return,
        else => {},
    }

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/sub");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "root/sub/file.txt", .data = "loop safe" });
    try tmp.dir.symLink(std.testing.io, "..", "root/sub/parent-link", .{ .is_directory = true });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, "root", testing.allocator);
    defer testing.allocator.free(root_path);

    const entries = try collectFiles(std.testing.io, testing.allocator, root_path, .{ .follow_symlinks = true });
    defer {
        for (entries) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(entries);
    }

    try testing.expectEqual(@as(usize, 1), entries.len);
    try testing.expect(std.mem.endsWith(u8, entries[0].path, "file.txt"));
}

test "walk can warn and skip unreadable child directories" {
    const testing = std.testing;
    const builtin = @import("builtin");

    switch (builtin.os.tag) {
        .windows, .wasi => return,
        else => {},
    }

    const WarningCapture = struct {
        writer: *std.Io.Writer.Allocating,

        pub fn warn(self: @This(), path: []const u8, err: anyerror) void {
            self.writer.writer.print("warning: skipping directory {s}: {s}\n", .{ path, @errorName(err) }) catch {};
        }
    };

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "root/blocked");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "root/visible.txt", .data = "visible" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "root/blocked/secret.txt", .data = "secret" });

    var blocked = try tmp.dir.openDir(std.testing.io, "root/blocked", .{ .iterate = true });
    defer blocked.close(std.testing.io);
    try blocked.setPermissions(std.testing.io, .fromMode(0));
    defer blocked.setPermissions(std.testing.io, .fromMode(0o755)) catch {};

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, "root", testing.allocator);
    defer testing.allocator.free(root_path);

    var warning_capture: std.Io.Writer.Allocating = .init(testing.allocator);
    defer warning_capture.deinit();

    const entries = try collectFilesWithWarnings(std.testing.io, testing.allocator, root_path, .{}, WarningCapture{
        .writer = &warning_capture,
    });
    defer {
        for (entries) |entry| entry.deinit(testing.allocator);
        testing.allocator.free(entries);
    }

    try testing.expectEqual(@as(usize, 1), entries.len);
    try testing.expect(std.mem.endsWith(u8, entries[0].path, "visible.txt"));
    try testing.expect(std.mem.containsAtLeast(u8, warning_capture.written(), 1, "warning: skipping directory "));
}

test "walk visitor can stop traversal early" {
    const testing = std.testing;

    const StopAfterFirst = struct {
        allocator: std.mem.Allocator,
        count: *usize,

        pub fn visit(self: @This(), entry: Entry) WalkError!void {
            defer entry.deinit(self.allocator);
            if (entry.kind != .file) return;
            self.count.* += 1;
            return error.StopWalk;
        }
    };

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(std.testing.io, "src/nested");
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "one.txt", .data = "one" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/two.txt", .data = "two" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "src/nested/three.txt", .data = "three" });

    const root_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", testing.allocator);
    defer testing.allocator.free(root_path);

    var count: usize = 0;
    walk(std.testing.io, testing.allocator, root_path, .{}, StopAfterFirst{
        .allocator = testing.allocator,
        .count = &count,
    }, NoopWarningHandler{}) catch |err| switch (err) {
        error.StopWalk => {},
        else => return err,
    };

    try testing.expectEqual(@as(usize, 1), count);
}
