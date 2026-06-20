const std = @import("std");

const StringLiteral = @import("../json/StringLiteral.zig");
const Allocator = std.mem.Allocator;

const GatewayResponse = @This();

pub fn build(allocator: Allocator, request_id: []const u8, payload_size: usize) ![]u8 {
    const inner_body = try std.fmt.allocPrint(
        allocator,
        "{{\"message\":\"Hello from Zig AWS Lambda runtime\",\"requestId\":\"{s}\",\"payloadSize\":{d},\"status\":\"success\"}}",
        .{ request_id, payload_size },
    );

    const escaped_inner_body = try StringLiteral.encode(allocator, inner_body);

    return std.fmt.allocPrint(
        allocator,
        "{{\"statusCode\":200,\"headers\":{{\"Content-Type\":\"application/json\",\"X-Powered-By\":\"Zig Lambda Runtime\"}},\"body\":{s}}}",
        .{escaped_inner_body},
    );
}
