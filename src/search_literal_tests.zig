const std = @import("std");
const grep = @import("zigrep").search.grep;

test "literal alternatives preserve the VM's ordered spans at every offset" {
    for ([_][]const u8{
        "(?:ab)|(?:a)",
        "(?:a)|(?:ab)",
        "abcd|b|bc",
        "x|é|ab",
        "ab|",
        "|ab",
        "ab|ab|b",
        "(?m:(?:(?:ab)|(?:a))|(?:b))",
    }) |pattern| {
        var searcher = try grep.Searcher.init(std.testing.allocator, pattern, .{});
        defer searcher.deinit();
        try std.testing.expect(searcher.literal_set != null);
        for ([_][]const u8{ "", "ababa\n", "zabcx\n", "éab\n", "xabcd" }) |input| {
            for (0..input.len + 1) |offset| {
                if (offset < input.len and input[offset] & 0xc0 == 0x80) continue;
                const expected = try searcher.engine.firstMatchFrom(searcher.program.?, input, offset);
                defer if (expected) |match| match.deinit(std.testing.allocator);
                const expected_span: ?grep.Span = if (expected) |match| .{ .start = match.span.start.?, .end = match.span.end.? } else null;
                try std.testing.expectEqual(expected_span, searcher.literal_set.?.find(input, offset));
            }
        }
        const report = (try searcher.reportFirstMatch("input", "ab")).?;
        defer report.deinit(std.testing.allocator);
        const bytes_report = (try searcher.reportFirstByteMatch("input", "ab")).?;
        defer bytes_report.deinit(std.testing.allocator);
        try std.testing.expectEqual(report.match_span, bytes_report.match_span);
    }
}

test "literal alternation optimization leaves operators captures and case folding on the VM" {
    for ([_][]const u8{ "(ab)|a", "^ab|a", "ab|a$", "a+|b", "a.|b", "[ab]|x", "\\bfoo|bar", "(?i:ab)|c", "ab(?:cd|ef)" }) |pattern| {
        var searcher = try grep.Searcher.init(std.testing.allocator, pattern, .{});
        defer searcher.deinit();
        try std.testing.expect(searcher.literal_set == null);
    }
    for ([_]grep.CaseMode{ .insensitive, .smart }) |case_mode| {
        var searcher = try grep.Searcher.init(std.testing.allocator, "ab|a", .{ .case_mode = case_mode });
        defer searcher.deinit();
        try std.testing.expect(searcher.literal_set == null);
    }
}
