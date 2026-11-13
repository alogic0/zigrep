const std = @import("std");
const command = @import("command.zig");

const zigrep = struct {
    pub const search = @import("search/root.zig");
};

pub const CliOptions = command.CliOptions;

pub const LoadedIgnore = struct {
    base_dir: []u8,
    matcher: zigrep.search.ignore.IgnoreMatcher,

    pub fn deinit(self: @This(), allocator: std.mem.Allocator) void {
        allocator.free(self.base_dir);
        self.matcher.deinit(allocator);
    }
};

pub const DirectoryFilter = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded_ignores: []const LoadedIgnore,
    globs: []const command.GlobSpec,

    pub fn walkFilter(self: *const DirectoryFilter) zigrep.search.walk.DirectoryFilter {
        return .{ .context = self, .allows = allows };
    }

    fn allows(context: *const anyopaque, path: []const u8) zigrep.search.walk.WalkError!bool {
        const self: *const DirectoryFilter = @ptrCast(@alignCast(context));
        if (self.loaded_ignores.len == 0) return true;
        const cwd = try std.process.currentPathAlloc(self.io, self.allocator);
        defer self.allocator.free(cwd);
        if (zigrep.search.glob.explicitlyAllows(self.globs, zigrep.search.glob.relativePath(cwd, path))) return true;
        return !try pathIsIgnored(self.io, self.allocator, path, true, self.loaded_ignores);
    }
};

pub fn filterEntries(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    entries: []const zigrep.search.walk.Entry,
    globs: []const command.GlobSpec,
    loaded_ignores: []const LoadedIgnore,
    type_matcher: zigrep.search.types.Matcher,
    include_types: []const []const u8,
    exclude_types: []const []const u8,
) ![]const zigrep.search.walk.Entry {
    var filtered: std.ArrayList(zigrep.search.walk.Entry) = .empty;
    defer filtered.deinit(allocator);

    for (entries) |entry| {
        if (!try entryAllowed(
            io,
            allocator,
            root_path,
            entry,
            globs,
            loaded_ignores,
            type_matcher,
            include_types,
            exclude_types,
        )) continue;
        try filtered.append(allocator, entry);
    }

    return filtered.toOwnedSlice(allocator);
}

pub fn entryAllowed(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    entry: zigrep.search.walk.Entry,
    globs: []const command.GlobSpec,
    loaded_ignores: []const LoadedIgnore,
    type_matcher: zigrep.search.types.Matcher,
    include_types: []const []const u8,
    exclude_types: []const []const u8,
) !bool {
    // Explicit file arguments bypass traversal filters, like rg.
    if (std.mem.eql(u8, root_path, entry.path)) return true;
    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    const relative = zigrep.search.glob.relativePath(cwd, entry.path);
    if (!zigrep.search.glob.allowsPath(globs, relative)) return false;
    if (!type_matcher.fileAllowed(include_types, exclude_types, relative)) return false;
    if (!zigrep.search.glob.explicitlyAllows(globs, relative) and
        try pathIsIgnored(io, allocator, entry.path, false, loaded_ignores)) return false;
    return true;
}

pub fn loadIgnoreMatchers(
    io: std.Io,
    allocator: std.mem.Allocator,
    root_path: []const u8,
    options: CliOptions,
) ![]LoadedIgnore {
    var loaded: std.ArrayList(LoadedIgnore) = .empty;
    errdefer {
        for (loaded.items) |item| item.deinit(allocator);
        loaded.deinit(allocator);
    }

    if (!options.no_ignore) {
        if (!options.no_ignore_vcs) {
            try loadVcsIgnoreChain(io, allocator, &loaded, root_path, options.no_ignore_parent);
        }
        for (options.ignore_files) |ignore_path| {
            try loadExplicitIgnoreFile(io, allocator, &loaded, ignore_path);
        }
    }

    return loaded.toOwnedSlice(allocator);
}

pub fn deinitLoadedIgnores(allocator: std.mem.Allocator, loaded: []LoadedIgnore) void {
    for (loaded) |item| item.deinit(allocator);
    allocator.free(loaded);
}

fn pathIsIgnored(
    io: std.Io,
    allocator: std.mem.Allocator,
    entry_path: []const u8,
    is_directory: bool,
    loaded_ignores: []const LoadedIgnore,
) !bool {
    if (loaded_ignores.len == 0) return false;
    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    var ignored = false;

    for (loaded_ignores) |loaded| {
        const relative = try std.fs.path.relativeAlloc(allocator, cwd, null, loaded.base_dir, entry_path);
        defer allocator.free(relative);
        if (isOutsideBaseDir(relative)) continue;
        if (loaded.matcher.matchResult(.{ .path = relative, .is_directory = is_directory, .match_ancestors = false })) |matched_ignore| {
            ignored = matched_ignore;
        }
    }

    return ignored;
}

fn isOutsideBaseDir(relative: []const u8) bool {
    if (relative.len == 0 or std.mem.eql(u8, relative, ".")) return true;
    if (std.mem.eql(u8, relative, "..")) return true;
    if (std.mem.startsWith(u8, relative, "../")) return true;
    if (std.fs.path.sep != '/' and std.mem.startsWith(u8, relative, "..\\")) return true;
    return false;
}

const max_git_pointer_bytes: usize = 8 * 1024;

const GitRootInfo = struct {
    is_boundary: bool,
    common_git_dir: ?[]u8 = null,

    fn deinit(self: GitRootInfo, allocator: std.mem.Allocator) void {
        if (self.common_git_dir) |dir| allocator.free(dir);
    }
};

const ChainDir = struct {
    dir_path: []u8,
    common_git_dir: ?[]u8 = null,

    fn deinit(self: ChainDir, allocator: std.mem.Allocator) void {
        allocator.free(self.dir_path);
        if (self.common_git_dir) |git_dir| allocator.free(git_dir);
    }
};

fn loadVcsIgnoreChain(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    root_path: []const u8,
    no_ignore_parent: bool,
) !void {
    const search_dir = try resolveSearchDir(io, allocator, root_path);
    defer allocator.free(search_dir);

    var dirs: std.ArrayList(ChainDir) = .empty;
    defer {
        for (dirs.items) |item| item.deinit(allocator);
        dirs.deinit(allocator);
    }

    var current = try allocator.dupe(u8, search_dir);
    while (true) {
        var git_root: GitRootInfo = blk: {
            errdefer allocator.free(current);
            break :blk try inspectGitRootAtDir(io, allocator, current);
        };
        const is_boundary = git_root.is_boundary;
        {
            errdefer {
                allocator.free(current);
                git_root.deinit(allocator);
            }
            try dirs.append(allocator, .{
                .dir_path = current,
                .common_git_dir = git_root.common_git_dir,
            });
        }

        if (no_ignore_parent or is_boundary) break;

        const parent_opt = std.fs.path.dirname(current);
        if (parent_opt == null) break;
        const parent = parent_opt.?;
        if (parent.len == 0 or std.mem.eql(u8, parent, current)) break;
        current = try allocator.dupe(u8, parent);
    }

    var index = dirs.items.len;
    while (index > 0) {
        index -= 1;
        const item = dirs.items[index];
        if (item.common_git_dir) |common_git_dir| {
            try loadGitInfoExclude(io, allocator, loaded, item.dir_path, common_git_dir);
        }
        try loadImplicitIgnoreFileAtDir(io, allocator, loaded, item.dir_path);
    }
}

fn parseGitdirPointer(bytes: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimEnd(u8, bytes, "\r\n");
    if (!std.mem.startsWith(u8, trimmed, "gitdir: ")) return null;
    const target = trimmed["gitdir: ".len..];
    if (target.len == 0) return null;
    if (std.mem.indexOfAny(u8, target, "\r\n\x00") != null) return null;
    return target;
}

fn parseCommondirPointer(bytes: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimEnd(u8, bytes, "\r\n");
    if (trimmed.len == 0) return null;
    if (std.mem.indexOfAny(u8, trimmed, "\r\n\x00") != null) return null;
    return trimmed;
}

fn readBoundedRegularFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    max_bytes: usize,
) (std.mem.Allocator.Error || std.Io.Cancelable)!?[]u8 {
    const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return null,
    };
    if (stat.kind != .file or stat.size == 0 or stat.size > max_bytes) return null;

    var file = std.Io.Dir.cwd().openFile(io, path, .{}) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return null,
    };
    defer file.close(io);

    const buf = try allocator.alloc(u8, max_bytes + 1);
    defer allocator.free(buf);

    var reader_buf: [512]u8 = undefined;
    var file_reader = file.reader(io, &reader_buf);
    const read_len = file_reader.interface.readSliceShort(buf) catch |err| switch (err) {
        error.ReadFailed => {
            if (file_reader.err) |io_err| {
                if (io_err == error.Canceled) return error.Canceled;
            }
            return null;
        },
    };
    if (read_len == 0 or read_len > max_bytes) return null;
    return try allocator.dupe(u8, buf[0..read_len]);
}

fn resolveExistingDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    base_dir: []const u8,
    raw_target: []const u8,
) (std.mem.Allocator.Error || std.Io.Cancelable)!?[]u8 {
    const candidate = if (std.fs.path.isAbsolute(raw_target))
        try allocator.dupe(u8, raw_target)
    else
        try std.fs.path.join(allocator, &.{ base_dir, raw_target });
    defer allocator.free(candidate);

    const canonical = std.Io.Dir.cwd().realPathFileAlloc(io, candidate, allocator) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return null,
    };
    defer allocator.free(canonical);

    const stat = std.Io.Dir.cwd().statFile(io, canonical, .{}) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return null,
    };
    if (stat.kind != .directory) return null;
    return try allocator.dupe(u8, canonical);
}

fn resolveCommonGitDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    gitdir: []const u8,
) (std.mem.Allocator.Error || std.Io.Cancelable)!?[]u8 {
    const commondir_path = try std.fs.path.join(allocator, &.{ gitdir, "commondir" });
    defer allocator.free(commondir_path);

    const stat = std.Io.Dir.cwd().statFile(io, commondir_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return try allocator.dupe(u8, gitdir),
        error.Canceled => return error.Canceled,
        else => return null,
    };
    if (stat.kind != .file or stat.size == 0 or stat.size > max_git_pointer_bytes) return null;

    const commondir_bytes = (try readBoundedRegularFile(io, allocator, commondir_path, max_git_pointer_bytes)) orelse
        return null;
    defer allocator.free(commondir_bytes);

    const commondir_target = parseCommondirPointer(commondir_bytes) orelse return null;
    return try resolveExistingDir(io, allocator, gitdir, commondir_target);
}

fn inspectGitRootAtDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    dir_path: []const u8,
) (std.mem.Allocator.Error || std.Io.Cancelable)!GitRootInfo {
    const dot_git = try std.fs.path.join(allocator, &.{ dir_path, ".git" });
    defer allocator.free(dot_git);

    const stat = std.Io.Dir.cwd().statFile(io, dot_git, .{}) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return .{ .is_boundary = false },
    };

    return switch (stat.kind) {
        .directory => blk: {
            const gitdir = (try resolveExistingDir(io, allocator, dir_path, ".git")) orelse
                break :blk .{ .is_boundary = true, .common_git_dir = null };
            defer allocator.free(gitdir);
            break :blk .{
                .is_boundary = true,
                .common_git_dir = try resolveCommonGitDir(io, allocator, gitdir),
            };
        },
        .file => blk: {
            const pointer_bytes = (try readBoundedRegularFile(io, allocator, dot_git, max_git_pointer_bytes)) orelse
                break :blk .{ .is_boundary = true, .common_git_dir = null };
            defer allocator.free(pointer_bytes);

            const gitdir_target = parseGitdirPointer(pointer_bytes) orelse
                break :blk .{ .is_boundary = true, .common_git_dir = null };

            const gitdir = (try resolveExistingDir(io, allocator, dir_path, gitdir_target)) orelse
                break :blk .{ .is_boundary = true, .common_git_dir = null };
            defer allocator.free(gitdir);

            break :blk .{
                .is_boundary = true,
                .common_git_dir = try resolveCommonGitDir(io, allocator, gitdir),
            };
        },
        else => .{ .is_boundary = false },
    };
}

fn resolveSearchDir(io: std.Io, allocator: std.mem.Allocator, root_path: []const u8) ![:0]u8 {
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(io, root_path, allocator);
    errdefer allocator.free(resolved);

    if (std.Io.Dir.cwd().openDir(io, root_path, .{})) |dir_opened| {
        var dir = dir_opened;
        dir.close(io);
        return resolved;
    } else |err| switch (err) {
        error.NotDir => {
            const dirname = std.fs.path.dirname(resolved) orelse ".";
            const duped = try allocator.dupeSentinel(u8, dirname, 0);
            allocator.free(resolved);
            return duped;
        },
        else => return err,
    }
}

fn loadGitInfoExclude(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    repo_root: []const u8,
    common_git_dir: []const u8,
) !void {
    const exclude_path = try std.fs.path.join(allocator, &.{ common_git_dir, "info", "exclude" });
    defer allocator.free(exclude_path);

    try loadOptionalIgnoreFileWithBase(io, allocator, loaded, exclude_path, repo_root);
}

fn loadImplicitIgnoreFileAtDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    dir_path: []const u8,
) !void {
    const ignore_path = try std.fs.path.join(allocator, &.{ dir_path, ".gitignore" });
    defer allocator.free(ignore_path);

    try loadOptionalIgnoreFileWithBase(io, allocator, loaded, ignore_path, dir_path);
}

fn loadOptionalIgnoreFileWithBase(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    ignore_path: []const u8,
    base_dir: []const u8,
) !void {
    const stat = std.Io.Dir.cwd().statFile(io, ignore_path, .{}) catch |err| switch (err) {
        error.Canceled => return error.Canceled,
        else => return,
    };
    if (stat.kind != .file) return;

    const buffer = zigrep.search.io.readFileOwned(io, allocator, ignore_path, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Canceled => return error.Canceled,
        else => return,
    };
    defer buffer.deinit(allocator);

    var matcher = try zigrep.search.ignore.compile(allocator, buffer.bytes);
    errdefer matcher.deinit(allocator);
    try loaded.append(allocator, .{
        .base_dir = try allocator.dupe(u8, base_dir),
        .matcher = matcher,
    });
}

fn loadExplicitIgnoreFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    ignore_path: []const u8,
) !void {
    const resolved = try std.Io.Dir.cwd().realPathFileAlloc(io, ignore_path, allocator);
    defer allocator.free(resolved);

    const buffer = try zigrep.search.io.readFileOwned(io, allocator, ignore_path, .{});
    defer buffer.deinit(allocator);

    var matcher = try zigrep.search.ignore.compile(allocator, buffer.bytes);
    errdefer matcher.deinit(allocator);
    const base_dir = std.fs.path.dirname(resolved) orelse ".";
    try loaded.append(allocator, .{
        .base_dir = try allocator.dupe(u8, base_dir),
        .matcher = matcher,
    });
}

test "parseGitdirPointer and parseCommondirPointer validate single-line paths" {
    const testing = std.testing;

    try testing.expectEqualStrings(
        "../main/.git/worktrees/wt",
        parseGitdirPointer("gitdir: ../main/.git/worktrees/wt\n").?,
    );
    try testing.expectEqualStrings(
        "/abs/repo/.git/worktrees/wt",
        parseGitdirPointer("gitdir: /abs/repo/.git/worktrees/wt\r\n").?,
    );
    try testing.expectEqualStrings(
        "../sep-git",
        parseGitdirPointer("gitdir: ../sep-git").?,
    );
    try testing.expect(parseGitdirPointer("") == null);
    try testing.expect(parseGitdirPointer("\r\n") == null);
    try testing.expect(parseGitdirPointer("gitdir: \n") == null);
    try testing.expect(parseGitdirPointer("gitdir:../no-space\n") == null);
    try testing.expect(parseGitdirPointer("not-gitdir: ../path\n") == null);
    try testing.expect(parseGitdirPointer("gitdir: ../path\nextra\n") == null);
    try testing.expect(parseGitdirPointer("gitdir: ../pa\x00th\n") == null);

    try testing.expectEqualStrings("../..", parseCommondirPointer("../..\n").?);
    try testing.expectEqualStrings("../..", parseCommondirPointer("../..\r\n").?);
    try testing.expectEqualStrings("/abs/.git", parseCommondirPointer("/abs/.git").?);
    try testing.expect(parseCommondirPointer("") == null);
    try testing.expect(parseCommondirPointer("\n") == null);
    try testing.expect(parseCommondirPointer("../..\nextra\n") == null);
    try testing.expect(parseCommondirPointer("../\x00..\n") == null);
}

test "loadIgnoreMatchers resolves worktree gitfile commondir and stops at git boundary" {
    const testing = std.testing;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(testing.io, "outer/main-repo/.git/info");
    try tmp.dir.createDirPath(testing.io, "outer/main-repo/.git/worktrees/wt");
    try tmp.dir.createDirPath(testing.io, "outer/wt/sub");

    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/.gitignore",
        .data = "outer_ignored.txt\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/main-repo/.git/info/exclude",
        .data = "exclude_only.txt\nunignored_by_wt.txt\n/root_only.txt\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/main-repo/.git/worktrees/wt/commondir",
        .data = "../..\r\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/wt/.git",
        .data = "gitdir: ../main-repo/.git/worktrees/wt\r\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/wt/.gitignore",
        .data = "!unignored_by_wt.txt\nwt_ignored.txt\n",
    });

    const wt_sub = try tmp.dir.realPathFileAlloc(testing.io, "outer/wt/sub", testing.allocator);
    defer testing.allocator.free(wt_sub);
    const wt_root = try tmp.dir.realPathFileAlloc(testing.io, "outer/wt", testing.allocator);
    defer testing.allocator.free(wt_root);

    const opts: CliOptions = .{ .paths = &.{wt_sub} };
    const loaded = try loadIgnoreMatchers(testing.io, testing.allocator, wt_sub, opts);
    defer deinitLoadedIgnores(testing.allocator, loaded);

    // Expects info/exclude followed by wt/.gitignore, without outer/.gitignore.
    try testing.expectEqual(@as(usize, 2), loaded.len);
    try testing.expectEqualStrings(wt_root, loaded[0].base_dir);
    try testing.expectEqualStrings(wt_root, loaded[1].base_dir);

    const check = struct {
        fn ignored(alloc: std.mem.Allocator, root: []const u8, rel: []const u8, matchers: []const LoadedIgnore) !bool {
            const full = try std.fs.path.join(alloc, &.{ root, rel });
            defer alloc.free(full);
            return pathIsIgnored(testing.io, alloc, full, false, matchers);
        }
    }.ignored;

    try testing.expect(!try check(testing.allocator, wt_root, "outer_ignored.txt", loaded));
    try testing.expect(try check(testing.allocator, wt_root, "exclude_only.txt", loaded));
    try testing.expect(!try check(testing.allocator, wt_root, "unignored_by_wt.txt", loaded));
    try testing.expect(try check(testing.allocator, wt_root, "wt_ignored.txt", loaded));
    try testing.expect(try check(testing.allocator, wt_root, "root_only.txt", loaded));
    try testing.expect(!try check(testing.allocator, wt_root, "sub/root_only.txt", loaded));
}

test "loadIgnoreMatchers falls back to gitdir without commondir and tolerates malformed or oversized pointers" {
    const testing = std.testing;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    // 1. Absolute gitdir without commondir loads <gitdir>/info/exclude.
    try tmp.dir.createDirPath(testing.io, "outer/sep-git/info");
    try tmp.dir.createDirPath(testing.io, "outer/wt-sep");
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/.gitignore",
        .data = "outer_ignored.txt\n",
    });
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/sep-git/info/exclude",
        .data = "sep_excluded.txt\n",
    });
    const sep_git_abs = try tmp.dir.realPathFileAlloc(testing.io, "outer/sep-git", testing.allocator);
    defer testing.allocator.free(sep_git_abs);
    const sep_pointer = try std.fmt.allocPrint(testing.allocator, "gitdir: {s}\n", .{sep_git_abs});
    defer testing.allocator.free(sep_pointer);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer/wt-sep/.git", .data = sep_pointer });

    const wt_sep = try tmp.dir.realPathFileAlloc(testing.io, "outer/wt-sep", testing.allocator);
    defer testing.allocator.free(wt_sep);
    {
        const loaded = try loadIgnoreMatchers(testing.io, testing.allocator, wt_sep, .{ .paths = &.{wt_sep} });
        defer deinitLoadedIgnores(testing.allocator, loaded);
        try testing.expectEqual(@as(usize, 1), loaded.len);
        try testing.expectEqualStrings(wt_sep, loaded[0].base_dir);
    }

    // 2. Malformed, missing-target, oversized .git and oversized/malformed commondir all stay safe boundaries.
    const huge = try testing.allocator.alloc(u8, max_git_pointer_bytes + 512);
    defer testing.allocator.free(huge);
    @memset(huge, 'x');

    try tmp.dir.createDirPath(testing.io, "outer/wt-malformed");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer/wt-malformed/.git", .data = "corrupt pointer\n" });

    try tmp.dir.createDirPath(testing.io, "outer/wt-missing");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer/wt-missing/.git", .data = "gitdir: ../absent-gitdir\n" });

    try tmp.dir.createDirPath(testing.io, "outer/wt-oversized");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer/wt-oversized/.git", .data = huge });

    try tmp.dir.createDirPath(testing.io, "outer/bad-common-gitdir");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "outer/bad-common-gitdir/commondir", .data = huge });
    try tmp.dir.createDirPath(testing.io, "outer/wt-bad-commondir");
    try tmp.dir.writeFile(testing.io, .{
        .sub_path = "outer/wt-bad-commondir/.git",
        .data = "gitdir: ../bad-common-gitdir\n",
    });

    for ([_][]const u8{
        "outer/wt-malformed",
        "outer/wt-missing",
        "outer/wt-oversized",
        "outer/wt-bad-commondir",
    }) |sub| {
        const dir_abs = try tmp.dir.realPathFileAlloc(testing.io, sub, testing.allocator);
        defer testing.allocator.free(dir_abs);
        const loaded = try loadIgnoreMatchers(testing.io, testing.allocator, dir_abs, .{ .paths = &.{dir_abs} });
        defer deinitLoadedIgnores(testing.allocator, loaded);
        // Stopped at .git file boundary before outer/.gitignore and skipped invalid info/exclude cleanly.
        try testing.expectEqual(@as(usize, 0), loaded.len);
    }
}
