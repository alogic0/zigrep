const std = @import("std");
const zigrep = struct {
    pub const search = @import("search/root.zig");
};
const command = @import("command.zig");
const search_entry_runner = @import("search_entry_runner.zig");
const search_execution = @import("search_execution.zig");
const search_output = @import("search_output.zig");
const search_result = @import("search_result.zig");

// Parallel search execution.
// This module owns worker-pool execution and aggregation for already-filtered
// entries. It does not own traversal or per-file search policy.

pub const CliOptions = command.CliOptions;
pub const SearchResult = search_result.SearchResult;

pub fn searchEntriesParallel(
    io: std.Io,
    stdout: *std.Io.Writer,
    stderr: *std.Io.Writer,
    entries: []const zigrep.search.walk.Entry,
    options: CliOptions,
    schedule: zigrep.search.schedule.Plan,
) !SearchResult {
    const worker_allocator = std.heap.smp_allocator;
    if (schedule.worker_count <= 1) return error.InvalidFlagValue;
    const matcher = options.matcher();
    const reporting = options.reporting();
    const entry_options: search_entry_runner.EntrySearchOptions = .{
        .traversal = options.traversal(),
        .matcher = matcher,
        .reporting = reporting,
    };

    const StoredOutput = struct {
        bytes: std.ArrayListUnmanaged(u8),
        searched_bytes: usize = 0,
        printed_bytes: usize = 0,
        matched_lines: usize = 0,
        matches: usize = 0,
        elapsed_ns: u64 = 0,
        matched: bool = false,
        skipped_binary: bool = false,
        path: ?[]u8 = null,

        fn deinit(self: @This()) void {
            var bytes = self.bytes;
            bytes.deinit(std.heap.smp_allocator);
            if (self.path) |path| std.heap.smp_allocator.free(path);
        }
    };

    const Context = struct {
        io: std.Io,
        stderr: *std.Io.Writer,
        entries: []const zigrep.search.walk.Entry,
        matcher: command.MatchOptions,
        reporting: command.ReportExecutionOptions,
        entry_options: search_entry_runner.EntrySearchOptions,
        schedule: zigrep.search.schedule.Plan,
        next_index: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
        result_reports: []?StoredOutput,
        first_error: ?anyerror = null,
        failed: std.atomic.Value(bool) = .init(false),
        warning_count: usize = 0,
        error_mutex: std.Io.Mutex = .init,
        warning_mutex: std.Io.Mutex = .init,

        fn setError(self: *@This(), err: anyerror) void {
            self.error_mutex.lockUncancelable(self.io);
            defer self.error_mutex.unlock(self.io);
            if (self.first_error == null) self.first_error = err;
            self.failed.store(true, .release);
        }

        fn runWorker(self: *@This()) void {
            var searcher = zigrep.search.grep.Searcher.init(std.heap.smp_allocator, self.matcher.pattern, .{
                .case_mode = self.matcher.case_mode,
                .fixed_strings = self.matcher.fixed_strings,
                .line_regexp = self.matcher.line_regexp,
                .multiline = self.matcher.multiline,
                .multiline_dotall = self.matcher.multiline_dotall,
            }) catch |err| {
                self.setError(err);
                return;
            };
            defer searcher.deinit();

            while (true) {
                if (self.failed.load(.acquire)) return;

                const start = self.next_index.fetchAdd(self.schedule.chunk_size, .monotonic);
                if (start >= self.entries.len) return;

                const end = @min(start + self.schedule.chunk_size, self.entries.len);
                for (start..end) |index| {
                    const entry = self.entries[index];
                    self.processEntry(&searcher, index, entry) catch |err| {
                        self.setError(err);
                        return;
                    };
                }
            }
        }

        fn processEntry(
            self: *@This(),
            searcher: *zigrep.search.grep.Searcher,
            index: usize,
            entry: zigrep.search.walk.Entry,
        ) !void {
            var file_arena_state = std.heap.ArenaAllocator.init(std.heap.smp_allocator);
            defer file_arena_state.deinit();
            const file_allocator = file_arena_state.allocator();
            var warnings: std.Io.Writer.Allocating = .init(file_allocator);
            defer warnings.deinit();
            var entry_output = search_entry_runner.searchEntryToOwnedOutput(
                self.io,
                file_allocator,
                std.heap.smp_allocator,
                &warnings.writer,
                searcher,
                entry,
                self.entry_options,
            ) catch |err| {
                if (try self.warnAndSkip(entry.path, err)) return;
                return err;
            };
            errdefer entry_output.deinit(std.heap.smp_allocator);
            if (entry_output.warning_emitted) {
                self.warning_mutex.lockUncancelable(self.io);
                defer self.warning_mutex.unlock(self.io);
                try self.stderr.writeAll(warnings.written());
                self.warning_count += 1;
                entry_output.deinit(std.heap.smp_allocator);
                return;
            }
            if (entry_output.skipped_binary) {
                self.result_reports[index] = .{
                    .bytes = .empty,
                    .searched_bytes = 0,
                    .printed_bytes = 0,
                    .matched_lines = 0,
                    .matches = 0,
                    .elapsed_ns = 0,
                    .matched = false,
                    .skipped_binary = true,
                    .path = null,
                };
                entry_output.deinit(std.heap.smp_allocator);
                return;
            }
            self.result_reports[index] = .{
                .bytes = entry_output.bytes,
                .searched_bytes = entry_output.searched_bytes,
                .printed_bytes = entry_output.printed_bytes,
                .matched_lines = entry_output.matched_lines,
                .matches = entry_output.matches,
                .elapsed_ns = entry_output.elapsed_ns,
                .matched = entry_output.matched,
                .skipped_binary = false,
                .path = if (self.reporting.output.heading) try std.heap.smp_allocator.dupe(u8, entry.path) else null,
            };
        }

        fn warnAndSkip(self: *@This(), path: []const u8, err: anyerror) !bool {
            self.warning_mutex.lockUncancelable(self.io);
            defer self.warning_mutex.unlock(self.io);
            const skipped = try search_execution.warnAndSkipFileError(self.stderr, path, err);
            if (skipped) self.warning_count += 1;
            return skipped;
        }
    };

    const result_reports = try worker_allocator.alloc(?StoredOutput, entries.len);
    defer worker_allocator.free(result_reports);
    @memset(result_reports, null);
    defer for (result_reports) |maybe_report| {
        if (maybe_report) |report| report.deinit();
    };

    var context = Context{
        .io = io,
        .stderr = stderr,
        .entries = entries,
        .matcher = matcher,
        .reporting = reporting,
        .entry_options = entry_options,
        .schedule = schedule,
        .result_reports = result_reports,
    };

    var workers: std.Io.Group = .init;
    defer workers.cancel(io);
    for (0..schedule.worker_count) |_| {
        workers.concurrent(io, Context.runWorker, .{&context}) catch |err| switch (err) {
            error.ConcurrencyUnavailable => context.runWorker(),
        };
    }
    try workers.await(io);

    if (context.first_error) |err| return err;

    var result: SearchResult = .{ .matched = false };
    result.stats.warnings_emitted += context.warning_count;
    var wrote_heading_group = false;
    for (result_reports) |maybe_report| {
        if (maybe_report) |report| {
            if (report.skipped_binary) {
                result.stats.skipped_binary_files += 1;
                continue;
            }
            result.stats.searched_files += 1;
            result.stats.searched_bytes += report.searched_bytes;
            result.stats.printed_bytes += report.printed_bytes;
            result.stats.matched_lines += report.matched_lines;
            result.stats.matches += report.matches;
            result.stats.elapsed_ns += report.elapsed_ns;
            if (report.matched) {
                if (reporting.output.heading) {
                    try search_output.writeHeadingBlock(stdout, report.path.?, report.bytes.items, &wrote_heading_group);
                } else {
                    try stdout.writeAll(report.bytes.items);
                }
                result.matched = true;
                result.stats.matched_files += 1;
            }
        }
    }
    return result;
}
