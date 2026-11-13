//! Long-line rendering fixtures checked against ripgrep 15.2.0.
const std = @import("std");
const t = @import("test_context.zig");

const input = "match short\nmatch ABCDEFGHIJKLMNOPQRSTUVWXYZ match 0123456789\n012345678901234567890123456789\nmatch last\n";

test "max columns omits or previews long lines without changing match status" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("input.txt", input);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--max-columns", "20", "match", "input.txt" }), 0, "match short\n[Omitted long matching line]\nmatch last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--max-columns=20", "--max-columns-preview", "match", "input.txt" }), 0, "match short\nmatch ABCDEFGHIJKLMN [... omitted end of long line]\nmatch last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--column", "-M20", "--max-columns-preview", "match", "input.txt" }), 0, "input.txt:1:1:match short\ninput.txt:2:1:match ABCDEFGHIJKLMN [... 1 more match]\ninput.txt:4:1:match last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nH", "--column", "-M20", "match", "input.txt" }), 0, "input.txt:1:1:match short\ninput.txt:2:1:[Omitted long line with 2 matches]\ninput.txt:4:1:match last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-M1", "absent", "input.txt" }), 1, "");
}

test "max columns zero preview alone and explicit preview disable are supported" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("input.txt", input);
    const unlimited = "match short\nmatch ABCDEFGHIJKLMNOPQRSTUVWXYZ match 0123456789\nmatch last\n";
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-M0", "--max-columns-preview", "match", "input.txt" }), 0, unlimited);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--max-columns-preview", "match", "input.txt" }), 0, unlimited);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-M20", "--max-columns-preview", "--no-max-columns-preview", "match", "input.txt" }), 0, "match short\n[Omitted long matching line]\nmatch last\n");
    for ([_][]const []const u8{ &.{ "--no-config", "--max-columns" }, &.{ "--no-config", "--max-columns=-1", "match" }, &.{ "--no-config", "-Mbad", "match" } }) |args| {
        const result = try ctx.cli(args);
        try t.expect(result, 2, "");
        try std.testing.expect(result.stderr.len != 0);
    }
}

test "max columns measures bytes including the input terminator and previews complete UTF8 characters" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("boundary.txt", "1234567890\n1234567890");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nM10", ".", "boundary.txt" }), 0, "1:[Omitted long matching line]\n2:1234567890\n");
    try ctx.write("unicode.txt", "ééééé\n猫猫猫\nmatch ééééé\nmatch 猫猫猫\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nM7", "--max-columns-preview", ".", "unicode.txt" }), 0, "1:ééééé [... omitted end of long line]\n2:猫猫猫 [... omitted end of long line]\n3:match é [... omitted end of long line]\n4:match 猫 [... omitted end of long line]\n");
}

test "max columns bounds matching and nonmatching context lines" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("context.txt", "12345678901234567890\nmatch 12345678901234567890 match\n12345678901234567890\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nC1", "-M10", "match", "context.txt" }), 0, "1-[Omitted long context line]\n2:[Omitted long matching line]\n3-[Omitted long context line]\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nC1", "-M10", "--max-columns-preview", "match", "context.txt" }), 0, "1-1234567890 [... omitted end of long line]\n2:match 1234 [... omitted end of long line]\n3-1234567890 [... omitted end of long line]\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-Un", "-M10", "--max-columns-preview", "match.*\\n.*", "context.txt" }), 0, "2:match 1234 [... omitted end of long line]\n3:1234567890 [... omitted end of long line]\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nC1", "--column", "-m1", "-M10", "--max-columns-preview", "match", "context.txt" }), 0, "1-1234567890 [... omitted end of long line]\n2:1:match 1234 [... 1 more match]\n3-1234567890 [... omitted end of long line]\n");
}

test "max columns bounds only matching and replacement output" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("input.txt", input);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-noM20", "match|[A-Z]+", "input.txt" }), 0, "1:match\n2:match\n2:[Omitted long matching line]\n2:match\n4:match\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-noM20", "--max-columns-preview", "match|[A-Z]+", "input.txt" }), 0, "1:match\n2:match\n2:ABCDEFGHIJKLMNOPQRST [... 0 more matches]\n2:match\n4:match\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nM20", "-r", "X", "match", "input.txt" }), 0, "1:X short\n2:[Omitted long line with 2 matches]\n4:X last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nM20", "--max-columns-preview", "-r", "X", "match", "input.txt" }), 0, "1:X short\n2:X ABCDEFGHIJKLMNOPQR [... 1 more match]\n4:X last\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-noM20", "--max-columns-preview", "-r", "ZZZZZZZZZZZZZZZZZZZZZZZZZ", "match", "input.txt" }), 0, "1:ZZZZZZZZZZZZZZZZZZZZ [... 0 more matches]\n2:ZZZZZZZZZZZZZZZZZZZZ [... 0 more matches]\n2:ZZZZZZZZZZZZZZZZZZZZ [... 0 more matches]\n4:ZZZZZZZZZZZZZZZZZZZZ [... 0 more matches]\n");
}

test "max columns leaves counts path reports quiet mode and JSON unchanged" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("input.txt", input);
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-cM1", "match", "input.txt" }), 0, "3\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-lM1", "match", "input.txt" }), 0, "input.txt\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-qM1", "match", "input.txt" }), 0, "");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-nvM20", "--max-columns-preview", "match", "input.txt" }), 0, "3:01234567890123456789 [... omitted end of long line]\n");
    try ctx.write("nonmatch.txt", "unrelated\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "--heading", "-nH", "-M20", "--max-columns-preview", "match", "input.txt", "nonmatch.txt" }), 0, "input.txt\n1:match short\n2:match ABCDEFGHIJKLMN [... omitted end of long line]\n4:match last\n");
    const result = try ctx.cli(&.{ "--no-config", "--json", "-M1", "--max-columns-preview", "match", "input.txt" });
    try t.expectClean(result, 0, null);
    var lines = std.mem.tokenizeScalar(u8, result.stdout, '\n');
    const baseline = try ctx.cli(&.{ "--no-config", "--json", "match", "input.txt" });
    try t.expectClean(baseline, 0, null);
    var baseline_lines = std.mem.tokenizeScalar(u8, baseline.stdout, '\n');
    var events: usize = 0;
    while (lines.next()) |line| {
        const parsed = try t.json.parse(ctx.allocator(), line);
        defer parsed.deinit();
        const original = try t.json.parse(ctx.allocator(), baseline_lines.next() orelse return error.MissingEvent);
        defer original.deinit();
        const event_type = try t.json.textField(parsed.value, "type");
        try std.testing.expectEqualStrings(try t.json.textField(original.value, "type"), event_type);
        if (std.mem.eql(u8, event_type, "match")) {
            try std.testing.expect(t.json.eql(parsed.value, original.value));
        } else if (std.mem.eql(u8, event_type, "end") or std.mem.eql(u8, event_type, "summary")) {
            const current_stats = try t.json.field(try t.json.field(parsed.value, "data"), "stats");
            const original_stats = try t.json.field(try t.json.field(original.value, "data"), "stats");
            for ([_][]const u8{ "matches", "matched_lines", "bytes_printed", "bytes_searched" }) |field| {
                try std.testing.expect(t.json.eql(try t.json.field(current_stats, field), try t.json.field(original_stats, field)));
            }
        }
        events += 1;
    }
    try std.testing.expectEqual(@as(usize, 6), events);
    try std.testing.expect(baseline_lines.next() == null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "match ABCDEFGHIJKLMNOPQRSTUVWXYZ match 0123456789") != null);
    try std.testing.expect(std.mem.indexOf(u8, result.stdout, "Omitted") == null);
}

test "max columns counts original matches without resetting absolute anchors" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("anchors.txt", "prefix match 1234567890\nprefix match 1234567890\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-n", "--column", "-M5", "match|(?-m:^prefix)", "anchors.txt" }), 0, "1:1:[Omitted long line with 2 matches]\n2:8:[Omitted long line with 1 matches]\n");
    try t.expectClean(try ctx.cli(&.{ "--no-config", "-n", "--column", "-M5", "--max-columns-preview", "match|(?-m:^prefix)", "anchors.txt" }), 0, "1:1:prefi [... 1 more match]\n2:8:prefi [... 1 more match]\n");
}

test "max columns bounds displayed output for growing synthetic lines" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    for ([_]usize{ 1024, 64 * 1024, 1024 * 1024 }) |length| {
        const bytes = try ctx.allocator().alloc(u8, length + 6);
        @memset(bytes, 'x');
        @memcpy(bytes[0..5], "match");
        bytes[bytes.len - 1] = '\n';
        try ctx.write("growing.txt", bytes);
        const result = try ctx.cli(&.{ "--no-config", "-M20", "--max-columns-preview", "match", "growing.txt" });
        try t.expectClean(result, 0, "matchxxxxxxxxxxxxxxx [... omitted end of long line]\n");
        try std.testing.expect(result.stdout.len < 80);
    }
}
