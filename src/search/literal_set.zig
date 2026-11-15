//! Ordered literal alternatives, using a sparse Aho-Corasick automaton.
const std = @import("std");
const Span = @import("report.zig").Span;

const Output = struct { pattern: usize, len: usize };
const Node = struct {
    edge: ?usize = null,
    failure: usize = 0,
    depth: usize = 0,
    first_pattern: usize = std.math.maxInt(usize),
    output: ?Output = null,
};
const Edge = struct { byte: u8, child: usize, next: ?usize };

pub const LiteralSet = struct {
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,
    root: [256]usize = @splat(0),

    pub fn init(allocator: std.mem.Allocator, patterns: []const []const u8) !LiteralSet {
        var self: LiteralSet = .{};
        errdefer self.deinit(allocator);
        try self.nodes.append(allocator, .{});
        for (patterns, 0..) |pattern, index| {
            var state: usize = 0;
            self.nodes.items[state].first_pattern = @min(self.nodes.items[state].first_pattern, index);
            for (pattern) |byte| {
                state = self.child(state, byte) orelse blk: {
                    const child_index = self.nodes.items.len;
                    const depth = self.nodes.items[state].depth + 1;
                    try self.nodes.append(allocator, .{ .depth = depth });
                    const edge_index = self.edges.items.len;
                    try self.edges.append(allocator, .{ .byte = byte, .child = child_index, .next = self.nodes.items[state].edge });
                    self.nodes.items[state].edge = edge_index;
                    if (state == 0) self.root[byte] = child_index;
                    break :blk child_index;
                };
                self.nodes.items[state].first_pattern = @min(self.nodes.items[state].first_pattern, index);
            }
            // Duplicate literals retain the first alternative's priority.
            if (self.nodes.items[state].output == null) self.nodes.items[state].output = .{ .pattern = index, .len = pattern.len };
        }
        try self.buildFailures(allocator);
        return self;
    }

    pub fn deinit(self: *LiteralSet, allocator: std.mem.Allocator) void {
        self.nodes.deinit(allocator);
        self.edges.deinit(allocator);
    }

    fn child(self: *const LiteralSet, state: usize, byte: u8) ?usize {
        if (state == 0) return if (self.root[byte] != 0) self.root[byte] else null;
        var edge_index = self.nodes.items[state].edge;
        while (edge_index) |index| {
            const edge = self.edges.items[index];
            if (edge.byte == byte) return edge.child;
            edge_index = edge.next;
        }
        return null;
    }

    fn advance(self: *const LiteralSet, from: usize, byte: u8) usize {
        var state = from;
        while (true) {
            if (self.child(state, byte)) |next| return next;
            if (state == 0) return 0;
            state = self.nodes.items[state].failure;
        }
    }

    fn buildFailures(self: *LiteralSet, allocator: std.mem.Allocator) !void {
        const queue = try allocator.alloc(usize, self.nodes.items.len);
        defer allocator.free(queue);
        var count: usize = 0;
        for (self.root) |child_index| {
            if (child_index == 0) continue;
            queue[count] = child_index;
            count += 1;
            if (self.nodes.items[child_index].output == null) self.nodes.items[child_index].output = self.nodes.items[0].output;
        }
        var index: usize = 0;
        while (index < count) : (index += 1) {
            const state = queue[index];
            var edge_index = self.nodes.items[state].edge;
            while (edge_index) |current| {
                const edge = self.edges.items[current];
                const failure = self.advance(self.nodes.items[state].failure, edge.byte);
                const node = &self.nodes.items[edge.child];
                node.failure = failure;
                // The longest terminal suffix has the earliest start. Its own
                // terminal, if present, is longer than every failure output.
                if (node.output == null) node.output = self.nodes.items[failure].output;
                queue[count] = edge.child;
                count += 1;
                edge_index = edge.next;
            }
        }
    }

    pub fn find(self: *const LiteralSet, haystack: []const u8, offset: usize) ?Span {
        if (offset > haystack.len) return null;
        var state: usize = 0;
        var end = offset;
        var best: ?Span = null;
        var priority: usize = std.math.maxInt(usize);
        while (true) {
            const node = self.nodes.items[state];
            if (node.output) |output| {
                const start = end - output.len;
                if (best == null or start < best.?.start or (start == best.?.start and output.pattern < priority)) {
                    best = .{ .start = start, .end = end };
                    priority = output.pattern;
                }
            }
            if (best) |span| {
                // A match is final when no still-active prefix can begin
                // earlier, or tie its start with a higher-priority branch.
                // This preserves leftmost-first semantics instead of returning
                // whichever literal happens to finish first.
                const earliest_active = end - node.depth;
                if (earliest_active > span.start or (earliest_active == span.start and node.first_pattern >= priority)) return span;
            }
            if (end == haystack.len) return best;
            state = self.advance(state, haystack[end]);
            end += 1;
        }
    }

    pub fn findWholeLines(self: *const LiteralSet, haystack: []const u8, offset: usize) ?Span {
        if (offset > haystack.len) return null;
        var start = offset;
        if (start != 0 and haystack[start - 1] != '\n') {
            start = (std.mem.indexOfScalarPos(u8, haystack, start, '\n') orelse return null) + 1;
        }
        while (start <= haystack.len) {
            var state: usize = 0;
            var end = start;
            var best: ?Span = null;
            var priority: usize = std.math.maxInt(usize);
            while (true) {
                const node = self.nodes.items[state];
                // Failure outputs can begin inside a line; only the terminal
                // for this complete trie prefix can satisfy the start boundary.
                if (node.output) |output| {
                    if (output.len == end - start and (end == haystack.len or haystack[end] == '\n') and output.pattern < priority) {
                        best = .{ .start = start, .end = end };
                        priority = output.pattern;
                    }
                }
                if (best != null and node.first_pattern >= priority) return best;
                if (end == haystack.len) break;
                state = self.child(state, haystack[end]) orelse break;
                end += 1;
            }
            if (best != null) return best;
            start = (std.mem.indexOfScalarPos(u8, haystack, start, '\n') orelse return null) + 1;
        }
        return null;
    }
};

fn naiveFind(patterns: []const []const u8, haystack: []const u8, offset: usize) ?Span {
    var start = offset;
    while (start <= haystack.len) : (start += 1) {
        for (patterns) |pattern| {
            if (std.mem.startsWith(u8, haystack[start..], pattern)) return .{ .start = start, .end = start + pattern.len };
        }
    }
    return null;
}

test "literal automaton agrees with ordered alternatives for all small binary inputs" {
    const literals = [_][]const u8{ "", "a", "b", "aa", "ab", "ba", "bb", "aba", "bab" };
    for (literals) |first| {
        for (literals) |second| {
            for (literals) |third| {
                const patterns = [_][]const u8{ first, second, third };
                var set = try LiteralSet.init(std.testing.allocator, &patterns);
                defer set.deinit(std.testing.allocator);
                var input: [5]u8 = undefined;
                for (0..32) |bits| {
                    for (&input, 0..) |*byte, index| byte.* = if (bits & (@as(usize, 1) << @intCast(index)) == 0) 'a' else 'b';
                    for (0..input.len + 1) |len| {
                        for (0..len + 2) |offset| {
                            try std.testing.expectEqual(naiveFind(&patterns, input[0..len], offset), set.find(input[0..len], offset));
                        }
                    }
                }
            }
        }
    }
}

fn allocationCase(allocator: std.mem.Allocator) !void {
    var set = try LiteralSet.init(allocator, &.{ "shared/path/first", "shared/path/second", "path", "" });
    defer set.deinit(allocator);
    try std.testing.expectEqual(Span{ .start = 0, .end = 17 }, set.find("shared/path/first!", 0).?);
}

test "literal automaton construction releases partial allocations" {
    // Force list growth to allocate, so page remapping cannot vary the number
    // of allocation sites between failure-injection runs.
    var no_resize = std.testing.FailingAllocator.init(std.testing.allocator, .{ .resize_fail_index = 0 });
    try std.testing.checkAllAllocationFailures(no_resize.allocator(), allocationCase, .{});
}

test "whole-line literal alternatives retain priorities and reject interior failure outputs" {
    const allocator = std.testing.allocator;
    var first = try LiteralSet.init(allocator, &.{ "foo", "foobar", "x\nb", "b", "" });
    defer first.deinit(allocator);
    try std.testing.expectEqual(Span{ .start = 2, .end = 8 }, first.findWholeLines("x\nfoobar\n", 0).?);
    try std.testing.expectEqual(Span{ .start = 3, .end = 4 }, first.findWholeLines("ax\nb", 0).?);
    try std.testing.expectEqual(Span{ .start = 5, .end = 5 }, first.findWholeLines("none\n", 1).?);
    var multiline = try LiteralSet.init(allocator, &.{ "a\nb", "a" });
    defer multiline.deinit(allocator);
    try std.testing.expectEqual(Span{ .start = 0, .end = 3 }, multiline.findWholeLines("a\nb\n", 0).?);
    try std.testing.expectEqual(@as(?Span, null), multiline.findWholeLines("a\nb\n", 1));
}
