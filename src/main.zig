const std = @import("std");
const Runtime = @import("runtime/Runtime.zig");

pub const std_options: std.Options = .{
    .signal_stack_size = null,
    .http_disable_tls = true,
    .enable_segfault_handler = false,
};

pub fn main(init: std.process.Init) !void {
    try Runtime.run(init);
}
