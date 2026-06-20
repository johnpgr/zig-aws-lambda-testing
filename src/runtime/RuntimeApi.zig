const std = @import("std");

const RuntimeApi = @This();

host: []const u8,
port: u16,

pub fn init(value: []const u8) !RuntimeApi {
    const colon = std.mem.lastIndexOfScalar(u8, value, ':') orelse return error.InvalidRuntimeApi;
    if (colon == 0 or colon + 1 >= value.len) return error.InvalidRuntimeApi;

    const port = try std.fmt.parseInt(u16, value[colon + 1 ..], 10);
    return .{
        .host = value[0..colon],
        .port = port,
    };
}
