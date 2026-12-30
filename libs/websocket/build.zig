const std = @import("std");
const c_translation = @import("c_translation");

fn developmentMode(b: *std.Build) !bool {
    if (comptime @hasDecl(std.Build, "root")) b.dependOnFileMetadata(b.path(".development"));
    const build_root = if (comptime @hasDecl(std.Build, "root")) b.root() else b.root;
    build_root.access(b.graph.io, ".development", .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const mod = b.addModule("websocket", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });

    // The only exported module. Everything below is developer-only: returning
    // early for a consumer keeps testingx, http, and the test binaries out of
    // its fetch path.

    // testingx provides the test runner and the bench engine. It is lazy
    // because only the root build uses it; a consumer never fetches it. On the
    // first configure pass it is not fetched yet, `dependencyLazy` returns
    // null, and the build runner fetches it and reruns this script.
    if (!(try developmentMode(b))) return;

    const testingx_dep = (b.dependencyLazy("testingx", .{ .target = target }) catch null);
    const test_runner: ?std.Build.Step.Compile.TestRunner = if (testingx_dep) |dep|
        .{ .path = dep.path("src/runner.zig"), .mode = .simple }
    else
        null;

    const mod_tests = b.addTest(.{
        .root_module = mod,
        .test_runner = test_runner,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);
    run_mod_tests.addPassthruArgs();
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_mod_tests.step);

    if (b.dependencyLazy("stdx", .{ .target = target }) catch null) |stdx| {
        const fragments_mod = b.createModule(.{
            .root_source_file = b.path("test/utf8_fragments.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
                .{ .name = "stdx", .module = stdx.module("stdx") },
            },
        });
        const fragments_tests = b.addTest(.{
            .root_module = fragments_mod,
            .test_runner = test_runner,
        });
        test_step.dependOn(&b.addRunArtifact(fragments_tests).step);
    }

    // permessage-deflate in the test scaffolding needs zlib. Zig 0.17 has no
    // `@cImport`, so the build translates `test/zlib.h` and the echo programs
    // import the result as `c`.
    const zlib_c = c_translation.add(b, .{
        .root_source_file = b.path("test/zlib.h"),
        .target = target,
        .optimize = optimize,
        .link_system_libs = &.{.{ .name = "zlib", .options = .{ .use_pkg_config = .force } }},
    });
    const zlib = zlib_c.createModule();

    const echo_server = b.addExecutable(.{
        .name = "echo-server",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/echo_server.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
                .{ .name = "c", .module = zlib },
            },
        }),
    });

    b.installArtifact(echo_server);

    const echo_run = b.addRunArtifact(echo_server);
    echo_run.addPassthruArgs();

    const echo_step = b.step("echo-server", "Run the Autobahn echo server");
    echo_step.dependOn(&echo_run.step);

    const echo_client = b.addExecutable(.{
        .name = "echo-client",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/echo_client.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
                .{ .name = "c", .module = zlib },
            },
        }),
    });
    b.installArtifact(echo_client);

    const examples_step = b.step("examples", "Build all examples");

    const blocking_echo = b.addExecutable(.{
        .name = "blocking-echo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/blocking-echo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
            },
        }),
    });
    b.installArtifact(blocking_echo);
    examples_step.dependOn(&blocking_echo.step);

    const http_upgrade = b.addExecutable(.{
        .name = "http-upgrade",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/http-upgrade.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
            },
        }),
    });
    b.installArtifact(http_upgrade);
    examples_step.dependOn(&http_upgrade.step);

    const blocking_client = b.addExecutable(.{
        .name = "blocking-client",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/blocking-client.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "websocket", .module = mod },
            },
        }),
    });
    b.installArtifact(blocking_client);
    examples_step.dependOn(&blocking_client.step);

    const run_autobahn = b.path("scripts/run-autobahn.nu");

    // The suite leaves the port in TIME_WAIT for a minute after a run, so a
    // second run against the same port fails to bind. Pick another one with
    // `-Dport=9003`, or because another checkout already holds 9002.
    const conformance_port = b.option(
        u16,
        "port",
        "Port for the conformance echo server (default 9002)",
    ) orelse 9002;
    const conformance_port_arg = b.fmt("{d}", .{conformance_port});

    const conformance_script = b.addSystemCommand(&.{"nu"});
    conformance_script.addFileArg(run_autobahn);
    conformance_script.addArtifactArg(echo_server);
    conformance_script.addArgs(&.{ conformance_port_arg, "echo-server", "fast" });
    conformance_script.step.dependOn(&echo_server.step);
    conformance_script.step.dependOn(&b.addInstallArtifact(echo_server, .{}).step);

    const conformance_step = b.step("conformance", "Run the fast Autobahn conformance suite");
    conformance_step.dependOn(&conformance_script.step);

    const conformance_full_script = b.addSystemCommand(&.{"nu"});
    conformance_full_script.addFileArg(run_autobahn);
    conformance_full_script.addArtifactArg(echo_server);
    conformance_full_script.addArgs(&.{ conformance_port_arg, "echo-server", "full" });
    conformance_full_script.step.dependOn(&b.addInstallArtifact(echo_server, .{}).step);

    const conformance_full_step = b.step(
        "conformance-full",
        "Run the full Autobahn conformance test suite",
    );
    conformance_full_step.dependOn(&conformance_full_script.step);

    const run_autobahn_client = b.path("scripts/run-autobahn-client.nu");

    const conformance_client_script = b.addSystemCommand(&.{"nu"});
    conformance_client_script.addFileArg(run_autobahn_client);
    conformance_client_script.addArtifactArg(echo_client);
    conformance_client_script.addArgs(&.{ "9001", "echo-client", "fast" });
    conformance_client_script.step.dependOn(&b.addInstallArtifact(echo_client, .{}).step);

    const conformance_client_step = b.step(
        "conformance-client",
        "Run the fast Autobahn client conformance suite",
    );
    conformance_client_step.dependOn(&conformance_client_script.step);

    const conformance_client_full_script = b.addSystemCommand(&.{"nu"});
    conformance_client_full_script.addFileArg(run_autobahn_client);
    conformance_client_full_script.addArtifactArg(echo_client);
    conformance_client_full_script.addArgs(&.{ "9001", "echo-client", "full" });
    conformance_client_full_script.step.dependOn(&b.addInstallArtifact(echo_client, .{}).step);

    const conformance_client_full_step = b.step(
        "conformance-client-full",
        "Run the full Autobahn client conformance test suite",
    );
    conformance_client_full_step.dependOn(&conformance_client_full_script.step);

    // The interop example: the WebSocket frame layer over the HTTP/1 machine
    // from baskingspot/http. Lazy, so a consumer never fetches it.
    if ((b.dependencyLazy("http", .{}) catch null)) |http_dep| {
        const http_echo = b.addExecutable(.{
            .name = "http-echo",
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/http-echo.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "websocket", .module = mod },
                    .{ .name = "http", .module = http_dep.module("http") },
                },
            }),
        });
        const http_echo_install = b.addInstallArtifact(http_echo, .{});
        examples_step.dependOn(&http_echo_install.step);

        const http_echo_run = b.addRunArtifact(http_echo);
        http_echo_run.addPassthruArgs();
        const http_echo_step = b.step(
            "example-http",
            "Run the baskingspot/http echo server",
        );
        http_echo_step.dependOn(&http_echo_run.step);

        const http_conformance = b.addSystemCommand(&.{"nu"});
        http_conformance.addFileArg(run_autobahn);
        http_conformance.addArtifactArg(http_echo);
        http_conformance.addArgs(&.{ "9004", "http-echo", "fast" });
        http_conformance.step.dependOn(&http_echo_install.step);

        const http_conf_step = b.step(
            "conformance-http",
            "Run Autobahn against the baskingspot/http echo server",
        );
        http_conf_step.dependOn(&http_conformance.step);
    }

    const fuzz_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("test/fuzz.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "websocket", .module = mod }},
    }) });
    b.step("fuzz", "Run the fuzz targets over their seeds").dependOn(&b.addRunArtifact(fuzz_tests).step);
}
