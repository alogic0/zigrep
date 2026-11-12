const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

fn versionFixture(ctx: *t.Context) !void {
    const config = try t.files.read(ctx.allocator(), t.io, .{ .path = try ctx.executable(t.options.versions_config), .limit = 64 * 1024 });
    try ctx.write("versions.zon", config);
    try ctx.write("build.zig.zon", ".{\n    .version = \"1.2.3\",\n    .minimum_zig_version = \"0.17.0\",\n}\n");
    try ctx.write("build.zig", "// preserve this comment\n    const app_version = \"1.2.3\";\n");
}

test "version CLI synchronizes only release markers in disposable files" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try versionFixture(&ctx);
    try t.expectClean(try ctx.run(t.options.version, &.{"get"}), 0, "1.2.3\n");
    try t.expectClean(try ctx.run(t.options.version, &.{ "set", "1.2.4" }), 0, null);
    try testing.expectEqualStrings(".{\n    .version = \"1.2.4\",\n    .minimum_zig_version = \"0.17.0\",\n}\n", try ctx.read("build.zig.zon"));
    try testing.expectEqualStrings("// preserve this comment\n    const app_version = \"1.2.4\";\n", try ctx.read("build.zig"));
    try t.expectClean(try ctx.run(t.options.version, &.{}), 0, "1.2.4\n");
}

test "version CLI rejects drift and invalid input without partial edits" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try versionFixture(&ctx);
    try ctx.write("build.zig", "    const app_version = \"9.9.9\";\n");
    try t.expect(try ctx.run(t.options.version, &.{"get"}), 1, "");
    try t.expectClean(try ctx.run(t.options.version, &.{ "set", "1.2.3" }), 0, null);
    const before = try ctx.read("build.zig.zon");
    try t.expect(try ctx.run(t.options.version, &.{ "set", "01.2.3" }), 1, "");
    try testing.expectEqualStrings(before, try ctx.read("build.zig.zon"));
    try ctx.write("build.zig", "// version marker is missing\n");
    try t.expect(try ctx.run(t.options.version, &.{ "set", "2.0.0" }), 1, "");
    try testing.expectEqualStrings(before, try ctx.read("build.zig.zon"));
    try testing.expectEqualStrings("// version marker is missing\n", try ctx.read("build.zig"));
}

test "checked runner preserves binary logs and refuses to replace an earlier run" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const args = &.{ "--output-root", "logs", "emit", "--", try ctx.executable(t.options.fixture), "emit" };
    try t.expectClean(try ctx.run(t.options.runner, args), 0, null);
    const log = try ctx.read("logs/emit.log");
    try testing.expectEqualStrings("stdout\x00bytes\nstderr bytes\n", log);
    const report = try t.json.parse(ctx.allocator(), try ctx.read("logs/emit.json"));
    defer report.deinit();
    try testing.expectEqualStrings("finished", try t.json.textField(report.value, "status"));
    try testing.expectEqualStrings("completed", try t.json.textField(report.value, "outcome"));
    try testing.expectEqual(@as(i64, 0), try t.json.integer(try t.json.field(report.value, "returncode")));
    try t.expect(try ctx.run(t.options.runner, args), 2, "");
    try testing.expectEqualStrings(log, try ctx.read("logs/emit.log"));
    const unchanged = try t.json.parse(ctx.allocator(), try ctx.read("logs/emit.json"));
    defer unchanged.deinit();
    try testing.expect(t.json.eql(report.value, unchanged.value));
}

test "checked runner distinguishes exit failure launch failure and timeout" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const fixture = try ctx.executable(t.options.fixture);
    try t.expectClean(try ctx.run(t.options.runner, &.{ "--output-root", "logs", "exit", "--", fixture, "exit", "7" }), 7, null);
    try t.expectClean(try ctx.run(t.options.runner, &.{ "--output-root", "logs", "missing", "--", "./no-such-executable" }), 127, null);
    try t.expectClean(try ctx.run(t.options.runner, &.{ "--output-root", "logs", "--timeout-ms", "500", "timeout", "--", fixture, "sleep" }), 124, null);
    for ([_][]const u8{ "exit", "missing", "timeout" }, [_][]const u8{ "completed", "failed", "timed_out" }, [_]i64{ 7, 127, 124 }) |label, outcome, code| {
        const parsed = try t.json.parse(ctx.allocator(), try ctx.read(try std.fmt.allocPrint(ctx.allocator(), "logs/{s}.json", .{label})));
        defer parsed.deinit();
        try testing.expectEqualStrings(outcome, try t.json.textField(parsed.value, "outcome"));
        try testing.expectEqual(code, try t.json.integer(try t.json.field(parsed.value, "returncode")));
        try testing.expectEqual(std.json.Value.null, try t.json.field(parsed.value, "cleanup_failure"));
        if (code == 127) try testing.expectEqualStrings("launch", try t.json.textField(parsed.value, "failure_phase"));
        if (code == 124) try testing.expect(try t.json.integer(try t.json.field(parsed.value, "wall_ns")) < 10 * std.time.ns_per_s);
    }
}

test "source audit reports imports and enforces explicitly configured boundaries" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("src/core/a.zig", "const b = @import(\"../ui/b.zig\");\n");
    try ctx.write("src/ui/b.zig", "pub const answer = 42;\n");
    const result = try ctx.run(t.options.audit, &.{ "--include", "src", "--json" });
    try t.expectClean(result, 0, null);
    const report = try t.json.parse(ctx.allocator(), result.stdout);
    defer report.deinit();
    try testing.expectEqual(@as(usize, 2), (try t.json.arr(report.value, "files")).len);
    try ctx.write("rules.json", "{\"schema_version\":1,\"rules\":[{\"name\":\"core independence\",\"from\":[{\"prefix\":\"src/core/\"}],\"deny\":[{\"prefix\":\"src/ui/\"}]}]}");
    const denied = try ctx.run(t.options.audit, &.{ "--include", "src", "--rules", "rules.json", "--json" });
    try t.expectClean(denied, 1, null);
    const violations = try t.json.parse(ctx.allocator(), denied.stdout);
    defer violations.deinit();
    try testing.expectEqual(@as(usize, 1), (try t.json.arr(violations.value, "violations")).len);
}

test "checked runner handles termination by cleaning up and finalizing its report" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    const spawn = try ctx.spawnOptions(t.options.runner, &.{ "--output-root", "logs", "cancel", "--", try ctx.executable(t.options.fixture), "ready-sleep" });
    var child = try t.process.Child.spawn(ctx.allocator(), t.io, spawn);
    defer child.deinit();
    const deadline = std.Io.Clock.awake.now(t.io).addDuration(.fromSeconds(5));
    while (true) {
        const bytes = ctx.read("logs/cancel.log") catch |err| switch (err) {
            error.FileNotFound => "",
            else => return err,
        };
        if (std.mem.eql(u8, bytes, "ready\n")) break;
        if (std.Io.Clock.awake.now(t.io).nanoseconds >= deadline.nanoseconds) return error.FixtureNotReady;
        try t.io.sleep(.fromMilliseconds(10), .awake);
    }
    try std.posix.kill(child.pid.?, .TERM);
    try testing.expectEqual(std.process.Child.Term{ .exited = 143 }, try child.wait(5_000));
    const parsed = try t.json.parse(ctx.allocator(), try ctx.read("logs/cancel.json"));
    defer parsed.deinit();
    try testing.expectEqualStrings("finished", try t.json.textField(parsed.value, "status"));
    try testing.expectEqualStrings("canceled", try t.json.textField(parsed.value, "outcome"));
    try testing.expectEqual(std.json.Value.null, try t.json.field(parsed.value, "cleanup_failure"));
    try testing.expectEqual(@as(i64, 143), try t.json.integer(try t.json.field(parsed.value, "returncode")));
}

test "source verifier accepts pinned bytes and detects a changed source" {
    var ctx = try t.Context.init();
    defer ctx.deinit();
    try ctx.write("source.zig", "original\n");
    const digest = try t.files.sha256(t.io, try ctx.path("source.zig"));
    try ctx.write("SHA256SUMS", try std.fmt.allocPrint(ctx.allocator(), "{x}  source.zig\n", .{&digest}));
    try t.expectClean(try ctx.run(t.options.verify, &.{"SHA256SUMS"}), 0, "");
    try ctx.write("source.zig", "modified\n");
    const changed = try ctx.run(t.options.verify, &.{"SHA256SUMS"});
    try t.expect(changed, 1, "");
    try testing.expect(std.mem.containsAtLeast(u8, changed.stderr, 1, "source digest mismatch: source.zig"));
}
