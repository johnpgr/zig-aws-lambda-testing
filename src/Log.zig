const std = @import("std");

const enabled = @import("builtin").mode == .Debug;

pub fn print(comptime fmt: []const u8, args: anytype) void {
    if (comptime !enabled) return;
    std.debug.print(fmt, args);
}
