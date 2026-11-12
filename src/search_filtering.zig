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
        if (std.mem.startsWith(u8, relative, "..")) continue;
        if (loaded.matcher.matchResult(.{ .path = relative, .is_directory = is_directory, .match_ancestors = false })) |matched_ignore| {
            ignored = matched_ignore;
        }
    }

    return ignored;
}

fn loadVcsIgnoreChain(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    root_path: []const u8,
    no_ignore_parent: bool,
) !void {
    const search_dir = try resolveSearchDir(io, allocator, root_path);
    defer allocator.free(search_dir);

    var dirs: std.ArrayList([]u8) = .empty;
    defer {
        for (dirs.items) |dir| allocator.free(dir);
        dirs.deinit(allocator);
    }

    var current = try allocator.dupe(u8, search_dir);
    while (true) {
        try dirs.append(allocator, current);
        if (no_ignore_parent) break;

        const parent_opt = std.fs.path.dirname(current);
        if (parent_opt == null) break;
        const parent = parent_opt.?;
        if (parent.len == 0 or std.mem.eql(u8, parent, current)) break;
        current = try allocator.dupe(u8, parent);
    }

    var index = dirs.items.len;
    while (index > 0) {
        index -= 1;
        try loadImplicitIgnoreFileAtDir(io, allocator, loaded, dirs.items[index]);
    }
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

fn loadImplicitIgnoreFileAtDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    loaded: *std.ArrayList(LoadedIgnore),
    dir_path: []const u8,
) !void {
    const ignore_path = try std.fs.path.join(allocator, &.{ dir_path, ".gitignore" });
    defer allocator.free(ignore_path);

    const buffer = zigrep.search.io.readFileOwned(io, allocator, ignore_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer buffer.deinit(allocator);

    const matcher = try zigrep.search.ignore.compile(allocator, buffer.bytes);
    try loaded.append(allocator, .{
        .base_dir = try allocator.dupe(u8, dir_path),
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

    const matcher = try zigrep.search.ignore.compile(allocator, buffer.bytes);
    const base_dir = std.fs.path.dirname(resolved) orelse ".";
    try loaded.append(allocator, .{
        .base_dir = try allocator.dupe(u8, base_dir),
        .matcher = matcher,
    });
}
