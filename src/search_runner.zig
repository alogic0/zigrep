const std = @import("std");
const zigrep = struct {
    pub const search = @import("search/root.zig");
};
const command = @import("command.zig");
const search_entry_runner = @import("search_entry_runner.zig");
const search_execution = @import("search_execution.zig");
const search_output = @import("search_output.zig");
const search_output_policy = @import("search_output_policy.zig");
const search_parallel = @import("search_parallel.zig");
const search_path_runner = @import("search_path_runner.zig");
const search_reporting = @import("search_reporting.zig");
const search_result = @import("search_result.zig");

// Top-level search coordination.
// This module owns high-level run coordination and the sequential entry loop,
// while delegating path traversal, parallel execution, per-file execution, and
// reporting to narrower modules.

pub const OutputOptions = command.OutputOptions;
pub const OutputFormat = command.OutputFormat;
pub const BinaryMode = command.BinaryMode;
pub const ReportMode = command.ReportMode;
pub const CliOptions = command.CliOptions;

pub const SearchStats = search_result.SearchStats;
pub const SearchResult = search_result.SearchResult;
const stdin_label = "stdin";
const stdin_json_label = "<stdin>";

pub fn runSearch(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    options: CliOptions,
) !u8 {
    return runSearchWithInput(io, allocator, stdout, stderr, options, "");
}

pub fn runSearchWithInput(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    options: CliOptions,
    stdin_bytes: []const u8,
) !u8 {
    const total_timer = std.Io.Timestamp.now(io, .awake);
    const traversal = options.traversal();
    const matcher = options.matcher();
    const reporting = options.reporting();
    if (matcher.multiline and
        (matcher.invert_match or
            reporting.max_count != null or
            (reporting.output.heading and reporting.report_mode != .lines)))
    {
        return error.InvalidFlagCombination;
    }
    if (matcher.multiline_dotall and !matcher.multiline) return error.InvalidFlagCombination;

    const type_matcher = try zigrep.search.types.init(allocator, traversal.type_adds);
    defer type_matcher.deinit(allocator);
    try zigrep.search.types.validateSelectedTypes(type_matcher, traversal.include_types, traversal.exclude_types);

    const effective_options = search_output_policy.effectivePathSearchOptions(io, options);
    const effective_traversal = effective_options.traversal();

    var result: SearchResult = .{ .matched = false };
    var path_failed = false;
    var stdin_used = false;
    var wrote_heading_group = false;
    for (effective_traversal.paths) |path| {
        const from_stdin = std.mem.eql(u8, path, "-");
        if (from_stdin) {
            if (stdin_used) continue;
            stdin_used = true;
        }
        if (effective_traversal.buffer_output or effective_options.output.heading) {
            var buffered_output: std.Io.Writer.Allocating = .init(allocator);
            defer buffered_output.deinit();

            const path_result = if (from_stdin)
                try searchStdin(io, allocator, &buffered_output.writer, effective_options, stdin_bytes)
            else
                search_path_runner.searchPath(
                    io,
                    allocator,
                    &buffered_output.writer,
                    stderr,
                    path,
                    effective_options,
                    type_matcher,
                    searchEntriesSequential,
                    searchEntriesParallel,
                ) catch |err| {
                    if (!try search_execution.warnAndSkipFileError(stderr, path, err)) return err;
                    path_failed = true;
                    continue;
                };
            if (path_result.matched) result.matched = true;
            result.stats.add(path_result.stats);
            if (effective_options.quiet and result.matched) return finishSearch(io, stdout, stderr, effective_options, result, total_timer, false);
            if (effective_options.output.heading and buffered_output.written().len != 0) {
                if (wrote_heading_group) try stdout.writeByte('\n');
                wrote_heading_group = true;
            }
            try stdout.writeAll(buffered_output.written());
            continue;
        }

        const path_result = if (from_stdin)
            try searchStdin(io, allocator, stdout, effective_options, stdin_bytes)
        else
            search_path_runner.searchPath(
                io,
                allocator,
                stdout,
                stderr,
                path,
                effective_options,
                type_matcher,
                searchEntriesSequential,
                searchEntriesParallel,
            ) catch |err| {
                if (!try search_execution.warnAndSkipFileError(stderr, path, err)) return err;
                path_failed = true;
                continue;
            };
        if (path_result.matched) result.matched = true;
        result.stats.add(path_result.stats);
        if (effective_options.quiet and result.matched) return finishSearch(io, stdout, stderr, effective_options, result, total_timer, false);
    }
    return finishSearch(io, stdout, stderr, effective_options, result, total_timer, path_failed);
}

fn finishSearch(io: std.Io, stdout: *std.Io.Writer, stderr: *std.Io.Writer, options: CliOptions, result: SearchResult, total_timer: std.Io.Timestamp, path_failed: bool) !u8 {
    if (options.output_format == .json and !options.quiet) {
        try search_output.writeJsonSummaryEvent(stdout, .{
            .bytes_searched = result.stats.searched_bytes,
            .bytes_printed = result.stats.printed_bytes,
            .searches = result.stats.searched_files,
            .searches_with_match = result.stats.matched_files,
            .matched_lines = result.stats.matched_lines,
            .matches = result.stats.matches,
            .elapsed_ns = result.stats.elapsed_ns,
            .elapsed_total_ns = @as(u64, @intCast(total_timer.untilNow(io, .awake).nanoseconds)),
        });
    }
    if (options.show_stats) try writeStats(stderr, result.stats, @as(u64, @intCast(total_timer.untilNow(io, .awake).nanoseconds)));
    return if (path_failed) 2 else if (result.matched) 0 else 1;
}

pub fn runStdinSearch(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    options: CliOptions,
    stdin_bytes: []const u8,
) !u8 {
    const total_timer = std.Io.Timestamp.now(io, .awake);
    const result = try searchStdin(io, allocator, stdout, options, stdin_bytes);
    return finishSearch(io, stdout, stderr, options, result, total_timer, false);
}

fn searchStdin(io: std.Io, allocator: std.mem.Allocator, stdout: *std.Io.Writer, options: CliOptions, stdin_bytes: []const u8) !SearchResult {
    const traversal = options.traversal();
    const matcher = options.matcher();
    const reporting = search_output_policy.effectiveStdinReporting(options);
    if (traversal.preprocessor != null or traversal.list_files) return error.InvalidFlagCombination;
    if (matcher.multiline and
        (matcher.invert_match or
            reporting.max_count != null or
            (reporting.output.heading and reporting.report_mode != .lines)))
    {
        return error.InvalidFlagCombination;
    }
    if (matcher.multiline_dotall and !matcher.multiline) return error.InvalidFlagCombination;

    var searcher = try zigrep.search.grep.Searcher.init(allocator, matcher.pattern, .{
        .case_mode = matcher.case_mode,
        .fixed_strings = matcher.fixed_strings,
        .line_regexp = matcher.line_regexp,
        .multiline = matcher.multiline,
        .multiline_dotall = matcher.multiline_dotall,
    });
    defer searcher.deinit();

    const search_bytes = try search_execution.prepareSearchBytes(io, allocator, stdin_label, stdin_bytes, traversal);
    defer if (search_bytes.ptr != stdin_bytes.ptr) allocator.free(search_bytes);

    const effective_binary_output = if (traversal.search_compressed)
        search_execution.decideBinaryBehavior(search_bytes, matcher) orelse {
            return .{ .matched = false, .stats = .{ .skipped_binary_files = 1 } };
        }
    else
        search_execution.decideBinaryBehavior(stdin_bytes, matcher) orelse {
            return .{ .matched = false, .stats = .{ .skipped_binary_files = 1 } };
        };
    const raw_text_output = search_execution.shouldRenderRawBinaryText(search_bytes, matcher);

    var json_capture: std.Io.Writer.Allocating = .init(allocator);
    defer json_capture.deinit();
    const show_heading = reporting.output.heading and !options.used_default_path and options.paths.len > 1;
    const output_writer = if (reporting.output_format == .json or show_heading or reporting.quiet) &json_capture.writer else stdout;
    const search_timer = std.Io.Timestamp.now(io, .awake);

    if (reporting.output_format == .json) {
        try search_output.writeJsonBeginEvent(output_writer, stdin_json_label);
    }

    const report = try search_reporting.writeFileOutput(
        allocator,
        output_writer,
        &searcher,
        if (reporting.output_format == .json) stdin_json_label else stdin_label,
        search_bytes,
        matcher.encoding,
        effective_binary_output,
        matcher.invert_match,
        reporting.output,
        reporting.output_format,
        reporting.report_mode,
        reporting.max_count,
        reporting.context_before,
        reporting.context_after,
        search_output_policy.displayMode(raw_text_output),
    );

    if (reporting.output_format == .json) {
        const pre_end_written = json_capture.written();
        const elapsed_ns = @as(u64, @intCast(search_timer.untilNow(io, .awake).nanoseconds));
        try search_output.writeJsonEndEvent(output_writer, stdin_json_label, .{
            .bytes_searched = search_bytes.len,
            .bytes_printed = pre_end_written.len,
            .searches = 1,
            .searches_with_match = if (report.matched) 1 else 0,
            .matched_lines = report.matched_lines,
            .matches = report.matches,
            .elapsed_ns = elapsed_ns,
        });
        if (!reporting.quiet) try stdout.writeAll(json_capture.written());
    } else if (show_heading and !reporting.quiet and report.matched) {
        var wrote_heading = false;
        try search_output.writeHeadingBlock(stdout, stdin_label, json_capture.written(), &wrote_heading);
    }

    const stats: SearchStats = .{
        .searched_files = 1,
        .matched_files = if (report.matched) 1 else 0,
        .searched_bytes = search_bytes.len,
        .printed_bytes = if (reporting.output_format == .json) json_capture.written().len else 0,
        .matched_lines = report.matched_lines,
        .matches = report.matches,
        .elapsed_ns = if (reporting.output_format == .json) @as(u64, @intCast(search_timer.untilNow(io, .awake).nanoseconds)) else 0,
    };
    return .{ .matched = report.matched, .stats = stats };
}

pub fn searchEntriesSequential(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    entries: []const zigrep.search.walk.Entry,
    options: CliOptions,
) !SearchResult {
    const matcher = options.matcher();
    const reporting = options.reporting();
    const entry_options: search_entry_runner.EntrySearchOptions = .{
        .traversal = options.traversal(),
        .matcher = matcher,
        .reporting = reporting,
    };
    var searcher = try zigrep.search.grep.Searcher.init(allocator, matcher.pattern, .{
        .case_mode = matcher.case_mode,
        .fixed_strings = matcher.fixed_strings,
        .line_regexp = matcher.line_regexp,
        .multiline = matcher.multiline,
        .multiline_dotall = matcher.multiline_dotall,
    });
    defer searcher.deinit();

    var result: SearchResult = .{ .matched = false };
    var wrote_heading_group = false;
    for (entries) |entry| {
        var file_arena_state = std.heap.ArenaAllocator.init(allocator);
        defer file_arena_state.deinit();
        const file_allocator = file_arena_state.allocator();
        var entry_output = try search_entry_runner.searchEntryToOwnedOutput(
            io,
            file_allocator,
            file_allocator,
            stderr,
            &searcher,
            entry,
            entry_options,
        );
        defer entry_output.deinit(file_allocator);

        if (entry_output.warning_emitted) {
            result.stats.warnings_emitted += 1;
            continue;
        }
        if (entry_output.skipped_binary) {
            result.stats.skipped_binary_files += 1;
            continue;
        }

        result.stats.searched_files += 1;
        result.stats.searched_bytes += entry_output.searched_bytes;
        result.stats.printed_bytes += entry_output.printed_bytes;
        result.stats.matched_lines += entry_output.matched_lines;
        result.stats.matches += entry_output.matches;
        result.stats.elapsed_ns += entry_output.elapsed_ns;
        if (entry_output.matched) {
            if (reporting.quiet) {
                result.matched = true;
                result.stats.matched_files += 1;
                return result;
            }
            if (reporting.output.heading) {
                try search_output.writeHeadingBlock(stdout, entry.path, entry_output.bytes.items, &wrote_heading_group);
            } else {
                try stdout.writeAll(entry_output.bytes.items);
            }
            result.matched = true;
            result.stats.matched_files += 1;
        }
    }

    return result;
}

pub fn runFileList(
    io: std.Io,
    allocator: std.mem.Allocator,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    options: CliOptions,
) !u8 {
    const traversal = options.traversal();
    const reporting = options.reporting();
    const type_matcher = try zigrep.search.types.init(allocator, traversal.type_adds);
    defer type_matcher.deinit(allocator);
    try zigrep.search.types.validateSelectedTypes(type_matcher, traversal.include_types, traversal.exclude_types);

    var any_listed = false;
    var path_failed = false;
    for (traversal.paths) |path| {
        const listed = search_path_runner.listPathFiles(
            io,
            allocator,
            stdout,
            stderr,
            path,
            options,
            type_matcher,
        ) catch |err| {
            if (!try search_execution.warnAndSkipFileError(stderr, path, err)) return err;
            path_failed = true;
            continue;
        };
        if (reporting.quiet and listed != 0) return 0;
        any_listed = any_listed or listed != 0;
    }

    return if (path_failed) 2 else if (any_listed) 0 else 1;
}

fn searchEntriesParallel(
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    entries: []const zigrep.search.walk.Entry,
    options: CliOptions,
    schedule: zigrep.search.schedule.Plan,
) !SearchResult {
    const worker_allocator = std.heap.smp_allocator;
    if (options.quiet or schedule.worker_count <= 1) {
        return searchEntriesSequential(io, worker_allocator, stdout, stderr, entries, options);
    }
    return search_parallel.searchEntriesParallel(io, stdout, stderr, entries, options, schedule);
}

fn writeStats(writer: *std.Io.Writer, stats: SearchStats, total_elapsed_ns: u64) !void {
    const search_secs_whole = stats.elapsed_ns / std.time.ns_per_s;
    const search_secs_frac = (stats.elapsed_ns % std.time.ns_per_s) / std.time.ns_per_us;
    const total_secs_whole = total_elapsed_ns / std.time.ns_per_s;
    const total_secs_frac = (total_elapsed_ns % std.time.ns_per_s) / std.time.ns_per_us;

    try writer.print(
        "\n{d} matches\n{d} matched lines\n{d} files contained matches\n{d} files searched\n{d} bytes printed\n{d} bytes searched\n{d}.{d:0>6} seconds spent searching\n{d}.{d:0>6} seconds total\n",
        .{
            stats.matches,
            stats.matched_lines,
            stats.matched_files,
            stats.searched_files,
            stats.printed_bytes,
            stats.searched_bytes,
            search_secs_whole,
            search_secs_frac,
            total_secs_whole,
            total_secs_frac,
        },
    );
    if (stats.skipped_binary_files != 0) {
        try writer.print("{d} {s} skipped as binary\n", .{
            stats.skipped_binary_files,
            if (stats.skipped_binary_files == 1) "file was" else "files were",
        });
    }
    if (stats.warnings_emitted != 0) {
        try writer.print("{d} {s} emitted\n", .{
            stats.warnings_emitted,
            if (stats.warnings_emitted == 1) "warning was" else "warnings were",
        });
    }
}
