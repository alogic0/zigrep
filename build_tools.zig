//! Development tools run on the build host and never enter the runtime module.
const std = @import("std");

pub fn add(b: *std.Build, exe: *std.Build.Step.Compile, bench: *std.Build.Step.Compile, unit_tests: *std.Build.Step, app_version: []const u8, optimize: std.builtin.OptimizeMode) void {
    const version = executable(b, "package-version", "tools/package_version.zig", optimize);
    const audit = executable(b, "source-audit", "tools/source_audit.zig", optimize);
    const runner = executable(b, "run-checked", "tools/run_checked.zig", optimize);
    const verifier = executable(b, "verify-tool-sources", "tools/verify_sources.zig", optimize);
    const fixture = executable(b, "process-fixture", "tools/fixtures/process.zig", optimize);
    const generator = executable(b, "gen-unicode-props", "tools/gen_unicode_props.zig", optimize);

    const verify = b.addRunArtifact(verifier);
    verify.setCwd(b.path("."));
    verify.has_side_effects = true;
    b.step("verify-tool-sources", "Verify pinned development tool source digests").dependOn(&verify.step);

    const version_run = command(b, version, &verify.step);
    version_run.addPassthruArgs();
    b.step("version", "Check release versions, or set MAJOR.MINOR.PATCH").dependOn(&version_run.step);
    const audit_run = command(b, audit, &verify.step);
    audit_run.addArgs(&.{ "--include", "src" });
    audit_run.addPassthruArgs();
    b.step("source-audit", "Audit Zig structure and imports; accepts --json and --rules").dependOn(&audit_run.step);
    const runner_run = command(b, runner, &verify.step);
    runner_run.addPassthruArgs();
    b.step("run-checked", "Run a command with a deadline, log, and JSON report").dependOn(&runner_run.step);

    const fmt = b.addFmt(.{
        .paths = &.{ b.path("build.zig"), b.path("build_tools.zig"), b.path("build.zig.zon"), b.path("versions.zon"), b.path("src"), b.path("tools") },
        .exclude_paths = &.{b.path("tools/vendor")},
        .check = true,
    });
    b.step("fmt", "Check project source formatting, excluding pinned providers").dependOn(&fmt.step);

    const options = b.addOptions();
    options.addOption([]const u8, "app_version", app_version);
    options.addOptionPath("binary", exe.getEmittedBin());
    options.addOptionPath("fixture", fixture.getEmittedBin());
    options.addOptionPath("version", version.getEmittedBin());
    options.addOptionPath("audit", audit.getEmittedBin());
    options.addOptionPath("runner", runner.getEmittedBin());
    options.addOptionPath("verify", verifier.getEmittedBin());
    options.addOptionPath("versions_config", b.path("versions.zon"));
    const options_module = options.createModule();
    const process = b.createModule(.{
        .root_source_file = b.path("tools/vendor/process/src/root.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    const cli_tests = acceptanceTests(b, "test-cli", "Test the built CLI in native subprocesses (Linux host)", "tools/cli_process_tests.zig", process, options_module, &verify.step, optimize);
    const tool_tests = acceptanceTests(b, "test-tools", "Test development tools in disposable workspaces (Linux host)", "tools/tool_tests.zig", process, options_module, &verify.step, optimize);

    const check = b.step("check", "Check formatting, builds, versions, source digests, unit and process tests");
    check.dependOn(&fmt.step);
    check.dependOn(&verify.step);
    check.dependOn(&exe.step);
    check.dependOn(&bench.step);
    check.dependOn(&generator.step);
    check.dependOn(unit_tests);
    check.dependOn(cli_tests);
    check.dependOn(tool_tests);
    const version_check = command(b, version, &verify.step);
    version_check.addArg("get");
    check.dependOn(&version_check.step);
}

fn executable(b: *std.Build, name: []const u8, source: []const u8, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    return b.addExecutable(.{ .name = name, .root_module = b.createModule(.{
        .root_source_file = b.path(source),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
}

fn command(b: *std.Build, exe: *std.Build.Step.Compile, verified: *std.Build.Step) *std.Build.Step.Run {
    const run = b.addRunArtifact(exe);
    run.setCwd(b.path("."));
    run.has_side_effects = true;
    run.step.dependOn(verified);
    return run;
}

fn acceptanceTests(b: *std.Build, name: []const u8, description: []const u8, source: []const u8, process: *std.Build.Module, options: *std.Build.Module, verified: *std.Build.Step, optimize: std.builtin.OptimizeMode) *std.Build.Step {
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path(source),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{ .{ .name = "process", .module = process }, .{ .name = "test_options", .module = options } },
    }) });
    const step = b.step(name, description);
    const run = command(b, tests, verified);
    step.dependOn(&run.step);
    return step;
}
