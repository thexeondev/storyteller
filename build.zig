const builtin = @import("builtin");
const std = @import("std");

const zig_version: std.SemanticVersion = .{
    .major = 0,
    .minor = 17,
    .patch = 1,
};

comptime {
    const zig_version_equal =
        zig_version.major == builtin.zig_version.major and
        zig_version.minor == builtin.zig_version.minor and
        zig_version.patch == builtin.zig_version.patch;

    if (!zig_version_equal) @compileError(std.fmt.comptimePrint(
        "unsupported zig version: expected {f}, found {f}",
        .{ zig_version, builtin.zig_version },
    ));
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{ .default_target = .{ .os_tag = .windows } });
    const optimize = b.standardOptimizeOption(.{});

    const collect_offsets_exe = b.addExecutable(.{
        .name = "storyteller-collect-offsets",
        .root_module = b.createModule(.{
            .optimize = .debug,
            .target = b.graph.host,
            .root_source_file = b.path("build/collect-offsets.zig"),
        }),
    });
    const collect_offsets = b.addRunArtifact(collect_offsets_exe);
    collect_offsets.expectExitCode(0);

    b.dependOnDirectoryContents(b.path("offsets"));

    var offsets_dir = try b.root.openDir(b.graph.io, "offsets", .{ .iterate = true });
    defer offsets_dir.close(b.graph.io);
    var offsets_dir_entries = offsets_dir.iterateAssumeFirstIteration();
    while (try offsets_dir_entries.next(b.graph.io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".") or entry.kind != .file)
            continue;

        const path = b.fmt("offsets/{s}", .{entry.name});
        collect_offsets.addFileArg2(b.path(path), .{});
    }
    const offsets_zon = collect_offsets.captureStdOut(.{ .basename = "offsets.zon" });

    const launcher = b.addExecutable(.{
        .name = "teller",
        .win32_manifest = b.addWriteFiles().add(
            "launcher.manifest",
            @embedFile("win32_manifest.xml"),
        ),
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/bootstrap.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(launcher);

    const dynlib = b.addLibrary(.{
        .name = "story",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/dynlib.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    dynlib.root_module.addAnonymousImport("offsets", .{ .root_source_file = offsets_zon });
    b.installArtifact(dynlib);

    const assets_dir = try b.root.openDir(b.graph.io, "assets", .{ .iterate = true });
    defer assets_dir.close(b.graph.io);

    var assets_dir_entries = assets_dir.iterateAssumeFirstIteration();
    while (try assets_dir_entries.next(b.graph.io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, ".") or entry.kind != .file)
            continue;

        dynlib.root_module.addAnonymousImport(
            entry.name,
            .{ .root_source_file = b.path(b.fmt("assets/{s}", .{entry.name})) },
        );
    }
}
