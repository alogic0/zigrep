//! Generate anonymous checksum manifests for the fixed-pattern scaling check.
//! Run: zig run tools/fixed_pattern_corpus.zig -- OUTPUT_DIRECTORY
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 2) return error.ExpectedOutputDirectory;
    const root = args[1];
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(init.io, root);
    const prefix = "local-state/validations/compiler-selection/completion/batch/artifacts/shared/";
    const digest: [64]u8 = @splat('a');
    var patterns: std.ArrayList(u8) = .empty;
    for (0..128) |index| {
        try patterns.print(allocator, "{s}compiler-{d:0>3}/compiler[fast]+.exe\n", .{ prefix, index });
        for ([_]usize{ 1, 8, 41, 128 }) |count| {
            if (index + 1 != count) continue;
            const path = try std.fmt.allocPrint(allocator, "{s}/patterns-{d}.txt", .{ root, count });
            try cwd.writeFile(init.io, .{ .sub_path = path, .data = patterns.items });
        }
    }
    var manifest: std.ArrayList(u8) = .empty;
    for (0..65536) |index| {
        try manifest.print(allocator, "{s}  {s}compiler-{d:0>3}/compiler[fast]+.exe\n", .{ digest, prefix, index % 256 });
        for ([_]usize{ 4096, 16384, 65536 }) |rows| {
            if (index + 1 != rows) continue;
            const path = try std.fmt.allocPrint(allocator, "{s}/manifest-{d}.sha256", .{ root, rows });
            try cwd.writeFile(init.io, .{ .sub_path = path, .data = manifest.items });
        }
    }
}
