const std = @import("std");
const command = @import("command.zig");
const search = @import("search/root.zig");
const runner = @import("search_runner.zig");
const pattern_files = @import("pattern_files.zig");

// Execution of parsed CLI command variants.
// This keeps command dispatch separate from parsing and from process-level
// entrypoint concerns.

pub const CliOptions = command.CliOptions;

pub const ParseResult = union(enum) {
    help,
    version,
    type_list: struct {
        type_adds: []const []const u8,

        pub fn deinit(self: @This(), allocator: std.mem.Allocator) void {
            allocator.free(self.type_adds);
        }
    },
    run: CliOptions,
};

pub fn deinitParseResult(parsed: ParseResult, allocator: std.mem.Allocator) void {
    switch (parsed) {
        .run => |opts| opts.deinit(allocator),
        .type_list => |opts| opts.deinit(allocator),
        .help, .version => {},
    }
}

pub fn executeParsedCommand(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    parsed: ParseResult,
    stdin_bytes: ?[]const u8,
) !u8 {
    return switch (parsed) {
        .type_list => |opts| blk: {
            const matcher = try search.types.init(allocator, opts.type_adds);
            defer matcher.deinit(allocator);
            try search.types.writeTypeList(stdout, matcher);
            break :blk 0;
        },
        .run => |opts| blk: {
            if (opts.list_files) break :blk runner.runFileList(io, allocator, stdout, stderr, opts);
            const resolved_pattern = if (opts.pattern_files.len != 0) try pattern_files.resolve(io, allocator, opts, stdin_bytes) else null;
            defer if (resolved_pattern) |resolved| resolved.deinit(allocator);
            var effective = opts;
            if (resolved_pattern) |resolved| {
                effective.pattern = resolved.pattern;
                effective.literal_patterns = resolved.literals;
                effective.fixed_strings = false;
            }
            // Search-tool anchors apply to lines by default, independently of
            // whether matching across newline bytes is enabled with -U.
            const line_pattern = if (!effective.fixed_strings and effective.literal_patterns == null)
                try std.fmt.allocPrint(allocator, "(?m:{s})", .{effective.pattern})
            else
                null;
            defer if (line_pattern) |pattern| allocator.free(pattern);
            if (line_pattern) |pattern| effective.pattern = pattern;
            if (stdin_bytes != null and opts.used_default_path and !pattern_files.usesStdin(opts.pattern_files)) {
                break :blk runner.runStdinSearch(io, allocator, stdout, stderr, effective, stdin_bytes.?);
            }
            const content = if (pattern_files.usesStdin(opts.pattern_files)) "" else stdin_bytes orelse "";
            break :blk runner.runSearchWithInput(io, allocator, stdout, stderr, effective, content);
        },
        .help, .version => unreachable,
    };
}
