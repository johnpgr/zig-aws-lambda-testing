const std = @import("std");

const Log = @import("../Log.zig");
const RuntimeApi = @import("RuntimeApi.zig");
const http = std.http;
const Client = http.Client;
const Io = std.Io;
const Allocator = std.mem.Allocator;

const Invocation = @This();

const max_body_size = 6 * 1024 * 1024;
const lambda_user_agent = "zig-lambda";
const lambda_request_id_header = "Lambda-Runtime-Aws-Request-Id";

request_id: []u8,
body: []u8,

pub fn next(allocator: Allocator, io: Io, runtime_api: RuntimeApi) !Invocation {
    var client: Client = .{ .allocator = allocator, .io = io };
    defer client.deinit();

    const uri = try runtimeUri(allocator, runtime_api, "/2018-06-01/runtime/invocation/next");

    var req = try client.request(.GET, uri, runtimeRequestOptions());
    defer req.deinit();

    try req.sendBodiless();
    var response = try req.receiveHead(&.{});

    if (@intFromEnum(response.head.status) != 200) {
        const error_body = readBody(allocator, &response) catch null;
        defer if (error_body) |body| allocator.free(body);
        Log.print("[error] Runtime API /next returned HTTP {d}: {s}\n", .{
            @intFromEnum(response.head.status),
            error_body orelse "",
        });
        return error.RuntimeApiNextFailed;
    }

    const request_id_value = findHeader(response.head, lambda_request_id_header) orelse return error.MissingRequestId;
    const request_id = try allocator.dupe(u8, request_id_value);
    if (request_id.len == 0) return error.MissingRequestId;

    const body = try readBody(allocator, &response);

    return .{
        .request_id = request_id,
        .body = body,
    };
}

pub fn sendResponse(
    allocator: Allocator,
    io: Io,
    runtime_api: RuntimeApi,
    request_id: []const u8,
    payload: []const u8,
) !void {
    var client: Client = .{ .allocator = allocator, .io = io };
    defer client.deinit();

    const path = try std.fmt.allocPrint(
        allocator,
        "/2018-06-01/runtime/invocation/{s}/response",
        .{request_id},
    );
    defer allocator.free(path);

    const uri = try runtimeUri(allocator, runtime_api, path);

    var req_options = runtimeRequestOptions();
    req_options.headers.content_type = .{ .override = "application/json" };

    var req = try client.request(.POST, uri, req_options);
    defer req.deinit();

    req.transfer_encoding = .{ .content_length = payload.len };
    var staging: [8192]u8 = undefined;
    var body_writer = try req.sendBodyUnflushed(&staging);
    try body_writer.writer.writeAll(payload);
    try body_writer.end();
    try req.connection.?.flush();

    var response = try req.receiveHead(&.{});

    if (response.head.status.class() != .success) {
        const error_body = readBody(allocator, &response) catch null;
        defer if (error_body) |body| allocator.free(body);
        Log.print("[error] Runtime API response POST returned HTTP {d}: {s}\n", .{
            @intFromEnum(response.head.status),
            error_body orelse "",
        });
        return error.RuntimeApiResponseFailed;
    }

    discardBody(&response);
}

fn runtimeRequestOptions() Client.RequestOptions {
    return .{
        .keep_alive = false,
        .redirect_behavior = .not_allowed,
        .headers = .{
            .user_agent = .{ .override = lambda_user_agent },
            .accept_encoding = .omit,
        },
    };
}

fn runtimeUri(allocator: Allocator, runtime_api: RuntimeApi, path: []const u8) !std.Uri {
    const url = try std.fmt.allocPrint(allocator, "http://{s}:{d}{s}", .{
        runtime_api.host,
        runtime_api.port,
        path,
    });
    // Uri.parse borrows from `url`; keep it alive until the HTTP request finishes.
    return try std.Uri.parse(url);
}

fn findHeader(head: Client.Response.Head, name: []const u8) ?[]const u8 {
    var it = head.iterateHeaders();
    while (it.next()) |header| {
        if (std.ascii.eqlIgnoreCase(header.name, name))
            return header.value;
    }
    return null;
}

fn readBody(allocator: Allocator, response: *Client.Response) ![]u8 {
    var transfer_buffer: [8192]u8 = undefined;
    const body_reader = response.reader(&transfer_buffer);

    if (response.head.content_length) |len| {
        if (len > max_body_size) return error.ResponseTooLarge;
        return try body_reader.readAlloc(allocator, @intCast(len));
    }

    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(allocator);

    while (true) {
        var chunk: [8192]u8 = undefined;
        const read_count = try body_reader.readSliceShort(&chunk);
        if (read_count == 0) break;
        try list.appendSlice(allocator, chunk[0..read_count]);
        if (list.items.len > max_body_size) return error.ResponseTooLarge;
    }

    return try list.toOwnedSlice(allocator);
}

fn discardBody(response: *Client.Response) void {
    var transfer_buffer: [8192]u8 = undefined;
    const body_reader = response.reader(&transfer_buffer);
    _ = body_reader.discardRemaining() catch {};
}
