const std = @import("std");
const Translator = @import("translate_c").Translator;

const Implementation = enum {
    naive,
    fork,
    epoll,
    udp,
    udp_select,

    pub fn path(self: Implementation) []const u8 {
        return switch (self) {
            .naive => "src/server-naive.zig",
            .fork => "src/server-fork.zig",
            .epoll => "src/server-epoll.zig",
            .udp => "src/server-udp.zig",
            .udp_select => "src/server-udp_select.zig",
        };
    }

    pub fn name(self: Implementation) []const u8 {
        const base = std.Io.Dir.path.basename(self.path());
        return std.mem.trimEnd(u8, base, ".zig");
    }
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const translate_c = b.dependency("translate_c", .{});

    const tr: Translator = .init(translate_c, .{
        .c_source_file = b.addWriteFiles().add("include.h",
            \\#include <sys/select.h>
        ),
        .target = target,
        .optimize = optimize,
    });

    const linux_mod = b.createModule(.{
        .root_source_file = b.path("src/lib/linux.zig"),
        .target = target,
        .optimize = optimize,
    });
    linux_mod.addImport("c", tr.mod);

    const server = b.option(Implementation, "impl", "Select which server implementation to run") orelse .fork;

    const exe_mod = b.createModule(.{
        .root_source_file = b.path(server.path()),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "linux", .module = linux_mod },
        },
    });

    const exe = b.addExecutable(.{
        .name = server.name(),
        .root_module = exe_mod,
    });

    b.installArtifact(exe);
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);
}
