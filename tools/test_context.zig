//! Disposable workspaces and bounded subprocesses for consumer acceptance tests.
const std = @import("std");
pub const process = @import("process");
pub const files = @import("vendor/test_support/src/files.zig");
pub const json = @import("vendor/test_support/src/json.zig");
pub const command = @import("vendor/test_support/src/file_command.zig").WithProcess(process);
pub const options = @import("test_options");
pub const io = std.testing.io;

pub const Context = struct {
    arena: *std.heap.ArenaAllocator,
    temp: std.testing.TmpDir,
    root: []const u8,
    env: std.process.Environ.Map,

    pub fn init() !Context {
        const arena = try std.testing.allocator.create(std.heap.ArenaAllocator);
        errdefer std.testing.allocator.destroy(arena);
        arena.* = .init(std.testing.allocator);
        errdefer arena.deinit();
        var temp = std.testing.tmpDir(.{});
        errdefer temp.cleanup();
        var env = try std.testing.environ.createMap(arena.allocator());
        _ = env.swapRemove("ZIGREP_CONFIG_PATH");
        return .{
            .arena = arena,
            .temp = temp,
            .root = try temp.dir.realPathFileAlloc(io, ".", arena.allocator()),
            .env = env,
        };
    }

    pub fn deinit(self: *Context) void {
        self.temp.cleanup();
        self.env.deinit();
        self.arena.deinit();
        std.testing.allocator.destroy(self.arena);
    }

    pub fn allocator(self: *Context) std.mem.Allocator {
        return self.arena.allocator();
    }

    pub fn path(self: *Context, relative: []const u8) ![]const u8 {
        return std.fs.path.join(self.allocator(), &.{ self.root, relative });
    }

    pub fn executable(self: *Context, name: []const u8) ![]const u8 {
        if (std.fs.path.isAbsolute(name)) return name;
        return std.Io.Dir.cwd().realPathFileAlloc(io, name, self.allocator());
    }

    pub fn write(self: *Context, relative: []const u8, bytes: []const u8) !void {
        if (std.fs.path.dirname(relative)) |parent| try self.temp.dir.createDirPath(io, parent);
        try self.temp.dir.writeFile(io, .{ .sub_path = relative, .data = bytes });
    }

    pub fn read(self: *Context, relative: []const u8) ![]const u8 {
        return files.read(self.allocator(), io, .{ .path = try self.path(relative), .limit = 1024 * 1024 });
    }

    pub fn spawnOptions(self: *Context, binary: []const u8, args: []const []const u8) !process.SpawnOptions {
        const argv = try self.allocator().alloc([]const u8, args.len + 1);
        argv[0] = try self.executable(binary);
        @memcpy(argv[1..], args);
        return .{ .argv = argv, .cwd = .{ .path = self.root }, .environ_map = &self.env };
    }

    pub fn run(self: *Context, binary: []const u8, args: []const []const u8) !process.Result {
        return process.run(self.allocator(), io, .{ .spawn = try self.spawnOptions(binary, args) });
    }

    pub fn cli(self: *Context, args: []const []const u8) !process.Result {
        return self.run(options.binary, args);
    }

    pub fn cliInput(self: *Context, args: []const []const u8, bytes: []const u8) !process.Result {
        try self.write("stdin", bytes);
        const input = try self.temp.dir.openFile(io, "stdin", .{});
        defer input.close(io);
        var spawn = try self.spawnOptions(options.binary, args);
        spawn.stdin = .{ .file = input };
        return process.run(self.allocator(), io, .{ .spawn = spawn });
    }
};

pub fn expect(result: process.Result, code: u8, stdout: ?[]const u8) !void {
    if (result.outcome != .completed or result.term != .exited or result.term.exited != code) {
        std.debug.print("\nprocess outcome={s}, term={any}\nstdout:\n{s}\nstderr:\n{s}\n", .{
            @tagName(result.outcome), result.term, result.stdout, result.stderr,
        });
    }
    try std.testing.expectEqual(process.Outcome.completed, result.outcome);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = code }, result.term);
    if (stdout) |bytes| try std.testing.expectEqualStrings(bytes, result.stdout);
}

pub fn expectClean(result: process.Result, code: u8, stdout: ?[]const u8) !void {
    try expect(result, code, stdout);
    try std.testing.expectEqualStrings("", result.stderr);
}
