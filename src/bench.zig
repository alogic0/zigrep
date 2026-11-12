const std = @import("std");
const zigrep = @import("zigrep");
const build_options = @import("build_options");

const SyntheticBenchCase = struct {
    name: []const u8,
    pattern: []const u8,
    haystack: []u8,
    iterations: usize,
    captures: bool,
};

const CorpusBenchCase = struct {
    name: []const u8,
    pattern: []const u8,
    root: []const u8,
    iterations: usize,
    captures: bool,
    parallel_jobs: ?usize = null,
};

const OutputBenchCase = struct {
    name: []const u8,
    root: []const u8,
    pattern: []const u8,
    iterations: usize,
    parallel_jobs: ?usize = null,
    buffer_output: bool = false,
    multiline: bool = false,
    encoding: zigrep.search.io.InputEncoding = .auto,
    read_strategy: zigrep.search.io.ReadStrategy = .mmap,
};

const Result = struct {
    ns_total: u64,
    ns_per_iter: u64,
    matched: bool,
    files: usize = 0,
    bytes: usize = 0,
};

const BenchMode = enum {
    full,
    smoke,
};

const CorpusRunResult = struct {
    matched: bool,
    files: usize,
    bytes: usize,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const allocator = std.heap.page_allocator;
    const mode = parseBenchMode(args);
    const synthetic_cases = try buildSyntheticCases(allocator);
    defer {
        for (synthetic_cases) |bench_case| allocator.free(bench_case.haystack);
        allocator.free(synthetic_cases);
    }

    const corpus_cases = buildCorpusCases();
    const output_root = try buildOutputBenchCorpus(io, allocator);
    defer allocator.free(output_root);
    const output_cases = try buildOutputCases(allocator, output_root);
    defer {
        for (output_cases) |bench_case| allocator.free(bench_case.root);
        allocator.free(output_cases);
    }

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writerStreaming(io, &stdout_buffer);
    const stdout = &stdout_writer.interface;
    var stderr_buffer: [1024]u8 = undefined;
    var stderr_writer = std.Io.File.stderr().writerStreaming(io, &stderr_buffer);
    const stderr = &stderr_writer.interface;

    const synthetic_slice = syntheticCasesForMode(synthetic_cases, mode);
    const corpus_slice = corpusCasesForMode(corpus_cases, mode);
    const output_slice = outputCasesForMode(output_cases, mode);
    const total_cases = synthetic_slice.len + corpus_slice.len + output_slice.len;
    var case_index: usize = 0;

    try stdout.print("kind,name,iterations,total_ns,ns_per_iter,matched,files,bytes\n", .{});
    for (synthetic_slice) |bench_case| {
        case_index += 1;
        try writeProgress(stderr, case_index, total_cases, "synthetic", bench_case.name);
        const result = try runSyntheticCase(io, allocator, bench_case);
        try stdout.print("synthetic,{s},{d},{d},{d},{},{d},{d}\n", .{
            bench_case.name,
            bench_case.iterations,
            result.ns_total,
            result.ns_per_iter,
            result.matched,
            result.files,
            result.bytes,
        });
        try stdout.flush();
    }
    for (corpus_slice) |bench_case| {
        case_index += 1;
        try writeProgress(stderr, case_index, total_cases, "corpus", bench_case.name);
        const result = try runCorpusCase(io, allocator, bench_case);
        try stdout.print("corpus,{s},{d},{d},{d},{},{d},{d}\n", .{
            bench_case.name,
            bench_case.iterations,
            result.ns_total,
            result.ns_per_iter,
            result.matched,
            result.files,
            result.bytes,
        });
        try stdout.flush();
    }
    for (output_slice) |bench_case| {
        case_index += 1;
        try writeProgress(stderr, case_index, total_cases, "output", bench_case.name);
        const result = try runOutputCase(io, allocator, bench_case);
        try stdout.print("output,{s},{d},{d},{d},{},{d},{d}\n", .{
            bench_case.name,
            bench_case.iterations,
            result.ns_total,
            result.ns_per_iter,
            result.matched,
            result.files,
            result.bytes,
        });
        try stdout.flush();
    }
    try stdout.flush();
}

fn writeProgress(
    stderr: *std.Io.Writer,
    current: usize,
    total: usize,
    kind: []const u8,
    name: []const u8,
) !void {
    try stderr.print("running {d}/{d}: {s},{s}\n", .{ current, total, kind, name });
    try stderr.flush();
}

fn parseBenchMode(args: []const []const u8) BenchMode {
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) return .smoke;
    }
    return .full;
}

fn syntheticCasesForMode(cases: []const SyntheticBenchCase, mode: BenchMode) []const SyntheticBenchCase {
    return switch (mode) {
        .full => cases,
        .smoke => cases[0..1],
    };
}

fn corpusCasesForMode(cases: []const CorpusBenchCase, mode: BenchMode) []const CorpusBenchCase {
    return switch (mode) {
        .full => cases,
        .smoke => cases[0..1],
    };
}

fn outputCasesForMode(cases: []const OutputBenchCase, mode: BenchMode) []const OutputBenchCase {
    return switch (mode) {
        .full => cases,
        .smoke => cases[0..2],
    };
}

fn runSyntheticCase(io: std.Io, allocator: std.mem.Allocator, bench_case: SyntheticBenchCase) !Result {
    const hir = try zigrep.compile(allocator, bench_case.pattern);
    defer hir.deinit(allocator);

    const program = try zigrep.regex.Nfa.compile(allocator, hir, .{ .simd_prefilter = build_options.simd_prefilter });
    defer program.deinit(allocator);

    var engine = zigrep.regex.Vm.MatchEngine.init(allocator);

    const start = std.Io.Timestamp.now(io, .awake).nanoseconds;
    var matched = false;
    var i: usize = 0;
    while (i < bench_case.iterations) : (i += 1) {
        if (bench_case.captures) {
            const found = try engine.firstMatch(program, bench_case.haystack);
            if (found) |match| {
                matched = true;
                match.deinit(allocator);
            } else {
                matched = false;
            }
        } else {
            matched = try engine.isMatch(program, bench_case.haystack);
        }
    }
    const end = std.Io.Timestamp.now(io, .awake).nanoseconds;

    const total_ns: u64 = @intCast(end - start);
    return .{
        .ns_total = total_ns,
        .ns_per_iter = total_ns / bench_case.iterations,
        .matched = matched,
        .files = 1,
        .bytes = bench_case.haystack.len,
    };
}

fn runCorpusCase(io: std.Io, allocator: std.mem.Allocator, bench_case: CorpusBenchCase) !Result {
    const hir = try zigrep.compile(allocator, bench_case.pattern);
    defer hir.deinit(allocator);

    const program = try zigrep.regex.Nfa.compile(allocator, hir, .{ .simd_prefilter = build_options.simd_prefilter });
    defer program.deinit(allocator);

    const entries = try zigrep.search.walk.collectFiles(io, allocator, bench_case.root, .{
        .include_hidden = false,
    });
    defer {
        for (entries) |entry| entry.deinit(allocator);
        allocator.free(entries);
    }

    const schedule = zigrep.search.schedule.plan(entries.len, .{
        .requested_jobs = bench_case.parallel_jobs,
    });

    const start = std.Io.Timestamp.now(io, .awake).nanoseconds;
    var last_run: CorpusRunResult = .{
        .matched = false,
        .files = 0,
        .bytes = 0,
    };
    var i: usize = 0;
    while (i < bench_case.iterations) : (i += 1) {
        last_run = if (schedule.parallel)
            try runCorpusParallel(io, entries, program, bench_case.captures)
        else
            try runCorpusSequential(io, allocator, entries, program, bench_case.captures);
    }
    const end = std.Io.Timestamp.now(io, .awake).nanoseconds;

    const total_ns: u64 = @intCast(end - start);
    return .{
        .ns_total = total_ns,
        .ns_per_iter = total_ns / bench_case.iterations,
        .matched = last_run.matched,
        .files = last_run.files,
        .bytes = last_run.bytes,
    };
}

fn runOutputCase(io: std.Io, allocator: std.mem.Allocator, bench_case: OutputBenchCase) !Result {
    const entries = try zigrep.search.walk.collectFiles(io, allocator, bench_case.root, .{
        .include_hidden = false,
    });
    defer {
        for (entries) |entry| entry.deinit(allocator);
        allocator.free(entries);
    }

    var bytes: usize = 0;
    for (entries) |entry| {
        const buffer = try zigrep.search.io.readFile(io, allocator, entry.path, .{ .strategy = .mmap });
        defer buffer.deinit(io, allocator);
        bytes += buffer.bytes().len;
    }

    const sink = try openOutputSink(
        io,
    );
    defer sink.deinit(io);

    const start = std.Io.Timestamp.now(io, .awake).nanoseconds;
    var matched = false;
    var i: usize = 0;
    while (i < bench_case.iterations) : (i += 1) {
        var stdout_buffer: [4096]u8 = undefined;
        var stdout_writer = sink.file.writer(io, &stdout_buffer);
        const stdout = &stdout_writer.interface;

        var stderr_buffer: [1024]u8 = undefined;
        var stderr_writer = sink.file.writer(io, &stderr_buffer);
        const stderr = &stderr_writer.interface;

        const exit_code = try zigrep.search_runner.runSearch(io, allocator, stdout, stderr, .{
            .pattern = bench_case.pattern,
            .paths = &.{bench_case.root},
            .parallel_jobs = bench_case.parallel_jobs,
            .read_strategy = bench_case.read_strategy,
            .buffer_output = bench_case.buffer_output,
            .multiline = bench_case.multiline,
            .encoding = bench_case.encoding,
        });
        try stdout.flush();
        try stderr.flush();
        try sink.reset(io);
        matched = exit_code == 0;
    }
    const end = std.Io.Timestamp.now(io, .awake).nanoseconds;

    const total_ns: u64 = @intCast(end - start);
    return .{
        .ns_total = total_ns,
        .ns_per_iter = total_ns / bench_case.iterations,
        .matched = matched,
        .files = entries.len,
        .bytes = bytes,
    };
}

fn runCorpusSequential(
    io: std.Io,
    allocator: std.mem.Allocator,
    entries: []const zigrep.search.walk.Entry,
    program: zigrep.regex.Nfa.Program,
    captures: bool,
) !CorpusRunResult {
    var engine = zigrep.regex.Vm.MatchEngine.init(allocator);
    var matched = false;
    var total_bytes: usize = 0;

    for (entries) |entry| {
        const buffer = try zigrep.search.io.readFile(io, allocator, entry.path, .{
            .strategy = .mmap,
        });
        defer buffer.deinit(io, allocator);

        total_bytes += buffer.bytes().len;
        matched = (try matchHaystack(allocator, &engine, program, buffer.bytes(), captures)) or matched;
    }

    return .{
        .matched = matched,
        .files = entries.len,
        .bytes = total_bytes,
    };
}

fn runCorpusParallel(
    io: std.Io,
    entries: []const zigrep.search.walk.Entry,
    program: zigrep.regex.Nfa.Program,
    captures: bool,
) !CorpusRunResult {
    const worker_allocator = std.heap.smp_allocator;
    const schedule = zigrep.search.schedule.plan(entries.len, .{});
    if (!schedule.parallel) {
        return runCorpusSequential(io, worker_allocator, entries, program, captures);
    }

    const Context = struct {
        io: std.Io,
        entries: []const zigrep.search.walk.Entry,
        program: zigrep.regex.Nfa.Program,
        captures: bool,
        schedule: zigrep.search.schedule.Plan,
        next_index: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
        any_matched: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
        total_bytes: std.atomic.Value(usize) = std.atomic.Value(usize).init(0),
        first_error: ?anyerror = null,
        failed: std.atomic.Value(bool) = .init(false),
        error_mutex: std.Io.Mutex = .init,

        fn setError(self: *@This(), err: anyerror) void {
            self.error_mutex.lockUncancelable(self.io);
            defer self.error_mutex.unlock(self.io);
            if (self.first_error == null) self.first_error = err;
            self.failed.store(true, .release);
        }

        fn runWorker(self: *@This()) void {
            var engine = zigrep.regex.Vm.MatchEngine.init(std.heap.smp_allocator);

            while (true) {
                if (self.failed.load(.acquire)) return;

                const start = self.next_index.fetchAdd(self.schedule.chunk_size, .monotonic);
                if (start >= self.entries.len) return;

                const end = @min(start + self.schedule.chunk_size, self.entries.len);
                for (start..end) |index| {
                    const entry = self.entries[index];
                    self.processEntry(&engine, entry) catch |err| {
                        self.setError(err);
                        return;
                    };
                }
            }
        }

        fn processEntry(
            self: *@This(),
            engine: *zigrep.regex.Vm.MatchEngine,
            entry: zigrep.search.walk.Entry,
        ) !void {
            const buffer = try zigrep.search.io.readFile(self.io, std.heap.smp_allocator, entry.path, .{
                .strategy = .mmap,
            });
            defer buffer.deinit(self.io, std.heap.smp_allocator);

            _ = self.total_bytes.fetchAdd(buffer.bytes().len, .monotonic);
            if (try matchHaystack(std.heap.smp_allocator, engine, self.program, buffer.bytes(), self.captures)) {
                self.any_matched.store(true, .monotonic);
            }
        }
    };

    var context = Context{
        .io = io,
        .entries = entries,
        .program = program,
        .captures = captures,
        .schedule = schedule,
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

    return .{
        .matched = context.any_matched.load(.monotonic),
        .files = entries.len,
        .bytes = context.total_bytes.load(.monotonic),
    };
}

fn matchHaystack(
    allocator: std.mem.Allocator,
    engine: *zigrep.regex.Vm.MatchEngine,
    program: zigrep.regex.Nfa.Program,
    haystack: []const u8,
    captures: bool,
) !bool {
    if (captures) {
        const found = try engine.firstMatch(program, haystack);
        if (found) |match| {
            match.deinit(allocator);
            return true;
        }
        return false;
    }
    return engine.isMatch(program, haystack);
}

fn buildSyntheticCases(allocator: std.mem.Allocator) ![]SyntheticBenchCase {
    const cases = try allocator.alloc(SyntheticBenchCase, 3);
    errdefer allocator.free(cases);

    cases[0] = .{
        .name = "prefilter_miss_ascii",
        .pattern = "needle.*suffix",
        .haystack = try buildHaystack(allocator, "abcdefghijklmnoqrstuvwxzy0123456789", 512, ""),
        .iterations = 40,
        .captures = false,
    };
    errdefer allocator.free(cases[0].haystack);

    cases[1] = .{
        .name = "lazy_dfa_ascii_match",
        .pattern = "error:[0-9]+:panic",
        .haystack = try buildHaystack(allocator, "info:123:keep-going\n", 256, "error:42:panic"),
        .iterations = 20,
        .captures = false,
    };
    errdefer allocator.free(cases[1].haystack);

    cases[2] = .{
        .name = "pike_vm_capture_match",
        .pattern = "(user=)([a-z0-9_]+)(.*)(status=)(ok|fail)",
        .haystack = try buildHaystack(allocator, "ts=1 component=auth latency=12\n", 128, "user=alice_42 role=admin status=ok"),
        .iterations = 10,
        .captures = true,
    };
    errdefer allocator.free(cases[2].haystack);

    return cases;
}

fn buildCorpusCases() []const CorpusBenchCase {
    return &.{
        .{
            .name = "repo_src_literal_seq",
            .pattern = "allocator",
            .root = "src",
            .iterations = 8,
            .captures = false,
            .parallel_jobs = 1,
        },
        .{
            .name = "repo_src_literal_parallel",
            .pattern = "allocator",
            .root = "src",
            .iterations = 8,
            .captures = false,
            .parallel_jobs = 4,
        },
        .{
            .name = "repo_docs_regex_seq",
            .pattern = "Completed in the [a-z-]+ pass",
            .root = "docs",
            .iterations = 10,
            .captures = false,
            .parallel_jobs = 1,
        },
        .{
            .name = "repo_src_capture_seq",
            .pattern = "(pub fn )([A-Za-z_]+)",
            .root = "src",
            .iterations = 6,
            .captures = true,
            .parallel_jobs = 1,
        },
    };
}

fn buildOutputCases(allocator: std.mem.Allocator, root: []const u8) ![]OutputBenchCase {
    const cases = try allocator.alloc(OutputBenchCase, 10);
    errdefer {
        var i: usize = 0;
        while (i < cases.len) : (i += 1) {
            if (cases[i].root.len != 0) allocator.free(cases[i].root);
        }
        allocator.free(cases);
    }
    @memset(cases, std.mem.zeroes(OutputBenchCase));

    cases[0] = .{
        .name = "high_match_seq",
        .root = try allocator.dupe(u8, root),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
    };
    cases[1] = .{
        .name = "high_match_seq_buffered",
        .root = try allocator.dupe(u8, root),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .buffer_output = true,
    };
    cases[2] = .{
        .name = "high_match_parallel",
        .root = try allocator.dupe(u8, root),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 4,
    };
    cases[3] = .{
        .name = "high_match_parallel_buffered",
        .root = try allocator.dupe(u8, root),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 4,
        .buffer_output = true,
    };
    cases[4] = .{
        .name = "multiline_utf8_off",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-utf8.txt", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
    };
    cases[5] = .{
        .name = "multiline_utf8_on",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-utf8.txt", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .multiline = true,
    };
    cases[6] = .{
        .name = "multiline_invalid_utf8_off",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-invalid.bin", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .encoding = .none,
    };
    cases[7] = .{
        .name = "multiline_invalid_utf8_on",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-invalid.bin", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .multiline = true,
        .encoding = .none,
    };
    cases[8] = .{
        .name = "multiline_utf16_off",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-utf16le.txt", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .encoding = .utf16le,
    };
    cases[9] = .{
        .name = "multiline_utf16_on",
        .root = try std.fmt.allocPrint(allocator, "{s}/multiline-utf16le.txt", .{root}),
        .pattern = "needle",
        .iterations = 6,
        .parallel_jobs = 1,
        .multiline = true,
        .encoding = .utf16le,
    };
    return cases;
}

fn buildOutputBenchCorpus(io: std.Io, allocator: std.mem.Allocator) ![]u8 {
    const cwd = std.Io.Dir.cwd();
    const root = ".zig-cache/bench-output-corpus";
    try cwd.createDirPath(io, root);

    var line_buffer: std.ArrayList(u8) = .empty;
    defer line_buffer.deinit(allocator);

    var file_index: usize = 0;
    while (file_index < 8) : (file_index += 1) {
        line_buffer.clearRetainingCapacity();
        var line_index: usize = 0;
        while (line_index < 256) : (line_index += 1) {
            try line_buffer.print(allocator, "needle line {d:0>3} in file {d:0>2}\n", .{ line_index, file_index });
        }

        var name_buffer: [64]u8 = undefined;
        const sub_path = try std.fmt.bufPrint(&name_buffer, "{s}/match-{d:0>2}.txt", .{ root, file_index });
        try cwd.writeFile(io, .{
            .sub_path = sub_path,
            .data = line_buffer.items,
        });
    }

    var utf8_lines: std.ArrayList(u8) = .empty;
    defer utf8_lines.deinit(allocator);
    var utf8_index: usize = 0;
    while (utf8_index < 256) : (utf8_index += 1) {
        try utf8_lines.print(allocator, "needle utf8 line {d:0>3}\n", .{utf8_index});
    }
    var path_buffer: [256]u8 = undefined;
    const utf8_path = try std.fmt.bufPrint(&path_buffer, "{s}/multiline-utf8.txt", .{root});
    try cwd.writeFile(io, .{
        .sub_path = utf8_path,
        .data = utf8_lines.items,
    });

    var invalid_lines: std.ArrayList(u8) = .empty;
    defer invalid_lines.deinit(allocator);
    var invalid_index: usize = 0;
    while (invalid_index < 256) : (invalid_index += 1) {
        try invalid_lines.appendSlice(allocator, "needle invalid line ");
        try invalid_lines.print(allocator, "{d:0>3}", .{invalid_index});
        try invalid_lines.appendSlice(allocator, " \xff\n");
    }
    const invalid_path = try std.fmt.bufPrint(&path_buffer, "{s}/multiline-invalid.bin", .{root});
    try cwd.writeFile(io, .{
        .sub_path = invalid_path,
        .data = invalid_lines.items,
    });

    var utf16_lines: std.ArrayList(u8) = .empty;
    defer utf16_lines.deinit(allocator);
    try utf16_lines.appendSlice(allocator, "\xff\xfe");
    var utf16_index: usize = 0;
    while (utf16_index < 256) : (utf16_index += 1) {
        const line = try std.fmt.allocPrint(allocator, "needle utf16 line {d:0>3}\n", .{utf16_index});
        defer allocator.free(line);
        for (line) |byte| {
            try utf16_lines.append(allocator, byte);
            try utf16_lines.append(allocator, 0);
        }
    }
    const utf16_path = try std.fmt.bufPrint(&path_buffer, "{s}/multiline-utf16le.txt", .{root});
    try cwd.writeFile(io, .{
        .sub_path = utf16_path,
        .data = utf16_lines.items,
    });

    return allocator.dupe(u8, root);
}

const OutputSink = struct {
    file: std.Io.File,
    truncates: bool,

    fn deinit(self: @This(), io: std.Io) void {
        self.file.close(io);
    }

    fn reset(self: @This(), io: std.Io) !void {
        if (!self.truncates) return;
        try self.file.setLength(io, 0);
    }
};

fn openOutputSink(
    io: std.Io,
) !OutputSink {
    const null_file = std.Io.Dir.openFileAbsolute(io, "/dev/null", .{ .mode = .write_only }) catch null;
    if (null_file) |file| {
        return .{ .file = file, .truncates = false };
    }

    const file = try std.Io.Dir.cwd().createFile(io, ".zig-cache/bench-output-sink.tmp", .{
        .read = false,
        .truncate = true,
    });
    return .{ .file = file, .truncates = true };
}

fn buildHaystack(allocator: std.mem.Allocator, chunk: []const u8, repeat_count: usize, suffix: []const u8) ![]u8 {
    const total_len = chunk.len * repeat_count + suffix.len;
    const buffer = try allocator.alloc(u8, total_len);

    var offset: usize = 0;
    var i: usize = 0;
    while (i < repeat_count) : (i += 1) {
        @memcpy(buffer[offset .. offset + chunk.len], chunk);
        offset += chunk.len;
    }
    @memcpy(buffer[offset..], suffix);
    return buffer;
}
