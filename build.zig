const std = @import("std");

pub fn build(b: *std.Build) void {
    const default_target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .linux,
        .abi = .gnu,
        .glibc_version = .{ .major = 2, .minor = 34, .patch = 0 },
    });

    const target = b.standardTargetOptions(.{ .default_target = default_target.query });
    const optimize = b.option(
        std.builtin.OptimizeMode,
        "optimize",
        "Prioritize performance, safety, or binary size",
    ) orelse .ReleaseSmall;

    const exe = b.addExecutable(.{
        .name = "bootstrap",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .single_threaded = true,
            .strip = true,
            .unwind_tables = .none,
        }),
        .linkage = .dynamic,
    });

    b.installArtifact(exe);

    const zip = b.addSystemCommand(&.{ "zip", "-j" });
    const lambda_zip = zip.addOutputFileArg("lambda.zip");
    zip.addArtifactArg(exe);

    const install_zip = b.addInstallFile(lambda_zip, "lambda.zip");
    b.getInstallStep().dependOn(&install_zip.step);

    const package_step = b.step("package", "Build zig-out/lambda.zip for AWS Lambda");
    package_step.dependOn(&install_zip.step);
}
