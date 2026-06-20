const std = @import("std");

const Log = @import("../Log.zig");
const VirtualMemory = @import("../memory/VirtualMemory.zig");
const Arena = @import("../memory/Arena.zig");
const GatewayResponse = @import("../handler/GatewayResponse.zig");
const Invocation = @import("Invocation.zig");
const RuntimeApi = @import("RuntimeApi.zig");

const arena_reserve_size = 64 * 1024 * 1024;
const scratch_reserve_size = 8 * 1024 * 1024;

const Runtime = @This();

pub fn run(init: std.process.Init) !void {
    const io = init.io;

    var vm = try VirtualMemory.init(arena_reserve_size, scratch_reserve_size);
    defer vm.deinit();

    var arena = Arena.init(&vm);
    var scratch_arena = arena.getScratch();

    const runtime_api_env = init.environ_map.get("AWS_LAMBDA_RUNTIME_API") orelse {
        Log.print("[fatal] AWS_LAMBDA_RUNTIME_API is not set; run this inside Lambda.\n", .{});
        return error.MissingRuntimeApi;
    };

    const runtime_api = try RuntimeApi.init(runtime_api_env);
    Log.print("[info] Zig Lambda runtime connecting to {s}:{d}\n", .{
        runtime_api.host,
        runtime_api.port,
    });

    while (true) {
        defer scratch_arena.clear();
        defer arena.clear();

        const temp = scratch_arena.allocator();
        const persistent = arena.allocator();

        const invocation = try Invocation.next(temp, io, runtime_api);

        Log.print("[info] received invocation {s} ({d} bytes)\n", .{
            invocation.request_id,
            invocation.body.len,
        });

        const gateway_response = try GatewayResponse.build(
            persistent,
            invocation.request_id,
            invocation.body.len,
        );

        try Invocation.sendResponse(temp, io, runtime_api, invocation.request_id, gateway_response);
        Log.print("[info] responded to invocation {s}\n", .{invocation.request_id});
    }
}
