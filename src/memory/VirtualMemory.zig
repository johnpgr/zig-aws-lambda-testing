//! Virtual-memory reserve/commit backing. Internal layer — application code
//! should use `Arena` and `Scratch`, not this type directly.
const VirtualMemory = @This();

const builtin = @import("builtin");
const std = @import("std");
const native_os = builtin.os.tag;
const assert = std.debug.assert;
const mem = std.mem;
const posix = std.posix;
const page_size_min = std.heap.page_size_min;

memory: []align(page_size_min) u8,
main_limit: usize,
committed: usize = 0,

pub const InitError = error{OutOfMemory} || posix.MMapError;

pub const CommitError = error{
    CommitFailed,
    SystemResources,
    OutOfMemory,
} || posix.UnexpectedError;

pub fn init(capacity: usize, scratch_capacity: usize) InitError!VirtualMemory {
    const page_size = std.heap.pageSize();
    const reserved = mem.alignForward(usize, capacity, page_size);
    const scratch_cap = mem.alignForward(usize, scratch_capacity, page_size);
    if (scratch_cap >= reserved) return error.OutOfMemory;

    const memory = try posix.mmap(
        null,
        reserved,
        .{},
        .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
        -1,
        0,
    );

    return .{
        .memory = memory,
        .main_limit = reserved - scratch_cap,
    };
}

pub fn deinit(self: *VirtualMemory) void {
    posix.munmap(self.memory);
    self.* = undefined;
}

pub fn scratchCapacity(self: VirtualMemory) usize {
    return self.memory.len - self.main_limit;
}

pub fn commitTo(self: *VirtualMemory, byte_end: usize) CommitError!void {
    const page_size = std.heap.pageSize();
    const commit_end = mem.alignForward(usize, byte_end, page_size);
    if (commit_end <= self.committed) return;

    switch (native_os) {
        .linux, .freebsd, .netbsd, .openbsd, .driverkit, .ios, .maccatalyst, .macos, .tvos, .visionos, .watchos => {
            const rc = std.os.linux.mprotect(
                self.memory.ptr + self.committed,
                commit_end - self.committed,
                .{ .READ = true, .WRITE = true },
            );
            if (rc != 0) switch (posix.errno(rc)) {
                .SUCCESS => unreachable,
                .NOMEM => return error.SystemResources,
                else => |err| return posix.unexpectedErrno(err),
            };
        },
        .windows => {
            var base_addr: ?*anyopaque = self.memory.ptr + self.committed;
            var size: std.os.windows.SIZE_T = commit_end - self.committed;
            const status = std.os.windows.ntdll.NtAllocateVirtualMemory(
                std.os.windows.GetCurrentProcess(),
                @ptrCast(&base_addr),
                0,
                &size,
                .{ .COMMIT = true },
                .{ .READWRITE = true },
            );
            if (status != .SUCCESS) return error.CommitFailed;
        },
        else => @compileError("VirtualMemory.commitTo unsupported OS"),
    }

    self.committed = commit_end;
}

const testing = std.testing;
const Arena = @import("Arena.zig");

test "VirtualMemory partitions main and scratch arenas" {
    const page_size = std.heap.pageSize();
    var vm = try init(4 * page_size, page_size);
    defer vm.deinit();

    var arena = Arena.init(&vm);
    var scratch = arena.getScratch();

    try testing.expectEqual(3 * page_size, arena.queryCapacity());
    try testing.expectEqual(page_size, scratch.queryCapacity());

    _ = try arena.allocator().alloc(u8, 64);
    _ = try scratch.allocator().alloc(u8, 128);
}
