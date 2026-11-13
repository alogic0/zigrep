const std = @import("std");
const t = @import("test_context.zig");
const testing = std.testing;

fn populateWorktreeFixture(ctx: *t.Context, use_absolute_gitdir: bool) !void {
    try ctx.write("outer/.gitignore", "outer_ignored.txt\n");
    try ctx.write(
        "outer/main-repo/.git/info/exclude",
        "exclude_ignored.txt\nunignored_in_wt.txt\n/anchored_exclude.txt\n/*_root.log\npruned_dir/\n",
    );
    try ctx.write("outer/main-repo/.git/worktrees/wt/commondir", "../..\n");
    try ctx.write("outer/main-repo/.gitignore", "repo_ignored.txt\n!unignored_in_wt.txt\n");

    const gitdir_line = if (use_absolute_gitdir)
        try std.fmt.allocPrint(ctx.allocator(), "gitdir: {s}\n", .{try ctx.path("outer/main-repo/.git/worktrees/wt")})
    else
        "gitdir: ../main-repo/.git/worktrees/wt\n";

    try ctx.write("outer/wt/.git", gitdir_line);
    try ctx.write("outer/wt/.gitignore", "repo_ignored.txt\n!unignored_in_wt.txt\n");

    for ([_][]const u8{
        "outer/wt/keep.txt",
        "outer/wt/outer_ignored.txt",
        "outer/wt/repo_ignored.txt",
        "outer/wt/exclude_ignored.txt",
        "outer/wt/unignored_in_wt.txt",
        "outer/wt/anchored_exclude.txt",
        "outer/wt/debug_root.log",
        "outer/wt/sub/anchored_exclude.txt",
        "outer/wt/sub/debug_root.log",
        "outer/wt/sub/exclude_ignored.txt",
        "outer/wt/sub/outer_ignored.txt",
        "outer/wt/sub/repo_ignored.txt",
        "outer/wt/pruned_dir/inside.txt",
    }) |rel| {
        try ctx.write(rel, "needle\n");
    }
}

test "worktree gitfile enforces boundary info exclude and ignore flags across modes" {
    for ([_]bool{ false, true }) |use_absolute_gitdir| {
        var ctx = try t.Context.init();
        defer ctx.deinit();
        try populateWorktreeFixture(&ctx, use_absolute_gitdir);

        // Searching outer/wt from workspace root honors info/exclude + wt/.gitignore and stops before outer/.gitignore.
        try t.expectClean(
            try ctx.cli(&.{ "--no-config", "--files", "--sort", "path", "outer/wt" }),
            0,
            "outer/wt/keep.txt\n" ++
                "outer/wt/outer_ignored.txt\n" ++
                "outer/wt/sub/anchored_exclude.txt\n" ++
                "outer/wt/sub/debug_root.log\n" ++
                "outer/wt/sub/outer_ignored.txt\n" ++
                "outer/wt/unignored_in_wt.txt\n",
        );

        try t.expectClean(
            try ctx.cli(&.{ "--no-config", "--sort", "path", "needle", "outer/wt" }),
            0,
            "outer/wt/keep.txt:needle\n" ++
                "outer/wt/outer_ignored.txt:needle\n" ++
                "outer/wt/sub/anchored_exclude.txt:needle\n" ++
                "outer/wt/sub/debug_root.log:needle\n" ++
                "outer/wt/sub/outer_ignored.txt:needle\n" ++
                "outer/wt/unignored_in_wt.txt:needle\n",
        );

        // Searching from inside the worktree root with omitted PATH (using "." fallback on /dev/null).
        {
            var spawn = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "--files", "--sort", "path" });
            spawn.cwd = .{ .path = try ctx.path("outer/wt") };
            try t.expectClean(
                try t.process.run(ctx.allocator(), t.io, .{ .spawn = spawn }),
                0,
                "keep.txt\n" ++
                    "outer_ignored.txt\n" ++
                    "sub/anchored_exclude.txt\n" ++
                    "sub/debug_root.log\n" ++
                    "sub/outer_ignored.txt\n" ++
                    "unignored_in_wt.txt\n",
            );
        }

        // Searching from inside outer/wt/sub walks up to outer/wt, stops there, and respects root-anchored rules.
        {
            var sub_default = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "--files", "--sort", "path" });
            sub_default.cwd = .{ .path = try ctx.path("outer/wt/sub") };
            try t.expectClean(
                try t.process.run(ctx.allocator(), t.io, .{ .spawn = sub_default }),
                0,
                "anchored_exclude.txt\ndebug_root.log\nouter_ignored.txt\n",
            );

            var sub_no_parent = try ctx.spawnOptions(t.options.binary, &.{ "--no-config", "--files", "--no-ignore-parent", "--sort", "path" });
            sub_no_parent.cwd = .{ .path = try ctx.path("outer/wt/sub") };
            try t.expectClean(
                try t.process.run(ctx.allocator(), t.io, .{ .spawn = sub_no_parent }),
                0,
                "anchored_exclude.txt\ndebug_root.log\nexclude_ignored.txt\nouter_ignored.txt\nrepo_ignored.txt\n",
            );
        }

        // --no-ignore-vcs bypasses both info/exclude and .gitignore while still honoring --ignore-file.
        try ctx.write("custom.ignore", "pruned_dir/\n*_root.log\n");
        try t.expectClean(
            try ctx.cli(&.{ "--no-config", "--files", "--no-ignore-vcs", "--ignore-file", "custom.ignore", "--sort", "path", "outer/wt" }),
            0,
            "outer/wt/anchored_exclude.txt\n" ++
                "outer/wt/exclude_ignored.txt\n" ++
                "outer/wt/keep.txt\n" ++
                "outer/wt/outer_ignored.txt\n" ++
                "outer/wt/repo_ignored.txt\n" ++
                "outer/wt/sub/anchored_exclude.txt\n" ++
                "outer/wt/sub/exclude_ignored.txt\n" ++
                "outer/wt/sub/outer_ignored.txt\n" ++
                "outer/wt/sub/repo_ignored.txt\n" ++
                "outer/wt/unignored_in_wt.txt\n",
        );

        // Explicit file argument still bypasses ignore rules.
        try t.expectClean(
            try ctx.cli(&.{ "--no-config", "needle", "outer/wt/exclude_ignored.txt" }),
            0,
            "needle\n",
        );
    }
}

test "separate gitdir without commondir and invalid or oversized pointers remain safe" {
    var ctx = try t.Context.init();
    defer ctx.deinit();

    try ctx.write("outer/.gitignore", "outer_ignored.txt\n");
    try ctx.write("outer/sep-git/info/exclude", "sep_excluded.txt\n");
    try ctx.write("outer/wt-sep/.git", "gitdir: ../sep-git\n");
    try ctx.write("outer/wt-sep/sep_excluded.txt", "needle\n");
    try ctx.write("outer/wt-sep/outer_ignored.txt", "needle\n");
    try ctx.write("outer/wt-sep/keep.txt", "needle\n");

    try t.expectClean(
        try ctx.cli(&.{ "--no-config", "--files", "--sort", "path", "outer/wt-sep" }),
        0,
        "outer/wt-sep/keep.txt\nouter/wt-sep/outer_ignored.txt\n",
    );

    const huge = try ctx.allocator().alloc(u8, 16 * 1024);
    @memset(huge, 'a');

    try ctx.write("outer/wt-bad/.git", "invalid gitfile\n");
    try ctx.write("outer/wt-bad/outer_ignored.txt", "needle\n");
    try ctx.write("outer/wt-huge/.git", huge);
    try ctx.write("outer/wt-huge/outer_ignored.txt", "needle\n");
    try ctx.write("outer/wt-dangling/.git", "gitdir: ../missing-gitdir\n");
    try ctx.write("outer/wt-dangling/outer_ignored.txt", "needle\n");

    for ([_][]const u8{ "outer/wt-bad", "outer/wt-huge", "outer/wt-dangling" }) |dir| {
        const expected = try std.fmt.allocPrint(ctx.allocator(), "{s}/outer_ignored.txt:needle\n", .{dir});
        try t.expectClean(try ctx.cli(&.{ "--no-config", "needle", dir }), 0, expected);
        try t.expectClean(try ctx.cli(&.{ "--no-config", "absent", dir }), 1, "");
    }
}
