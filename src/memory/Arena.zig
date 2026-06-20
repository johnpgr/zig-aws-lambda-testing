//! Fleury-style bump arena backed by a `VirtualMemory` region.
//!
//! This is the allocator you pass through your codebase (`Arena *` in Ryan
//! Fleury's terms). Open a sibling scratch arena with `getScratch`.
const Arena = @This();

const VirtualMemory = @import("VirtualMemory.zig");
const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const assert = std.debug.assert;
const mem = std.mem;

backing: *VirtualMemory,
memory: []align(std.heap.page_size_min) u8,
base_offset: usize,
used: usize = 0,

pub fn init(backing: *VirtualMemory) Arena {
    return .{
        .backing = backing,
        .memory = backing.memory[0..backing.main_limit],
        .base_offset = 0,
    };
}

/// Sibling scratch arena carved from the same backing (`GetScratch`).
pub fn getScratch(self: *const Arena) Arena {
    assert(self.base_offset == 0);
    return .{
        .backing = self.backing,
        .memory = @alignCast(self.backing.memory[self.backing.main_limit..]),
        .base_offset = self.backing.main_limit,
    };
}

pub fn getPos(self: Arena) usize {
    return self.used;
}

pub fn restore(self: *Arena, pos: usize) void {
    assert(pos <= self.memory.len);
    self.used = pos;
}

pub fn clear(self: *Arena) void {
    self.used = 0;
}

pub fn queryCapacity(self: Arena) usize {
    return self.memory.len;
}

pub fn queryUsed(self: Arena) usize {
    return self.used;
}

pub fn ownsSlice(self: *const Arena, slice: []const u8) bool {
    if (slice.len == 0) return self.memory.len == 0;
    const base = @intFromPtr(self.memory.ptr);
    const region_end = base + self.memory.len;
    const start = @intFromPtr(slice.ptr);
    const last = @intFromPtr(slice.ptr + slice.len - 1);
    return base <= start and last < region_end;
}

pub fn isLastAllocation(self: *const Arena, buf: []const u8) bool {
    return buf.ptr + buf.len == self.memory.ptr + self.used;
}

pub fn allocator(self: *Arena) Allocator {
    return .{
        .ptr = self,
        .vtable = &.{
            .alloc = alloc,
            .resize = resize,
            .remap = remap,
            .free = free,
        },
    };
}

fn bump(self: *Arena, n: usize, alignment: Alignment) VirtualMemory.CommitError![*]u8 {
    assert(n > 0);

    const adjust_off = mem.alignPointerOffset(self.memory.ptr + self.used, alignment.toByteUnits()) orelse
        return error.OutOfMemory;
    const adjusted = self.used + adjust_off;
    const new_used = adjusted + n;
    if (new_used > self.memory.len) return error.OutOfMemory;

    try self.backing.commitTo(self.base_offset + new_used);
    self.used = new_used;
    return self.memory.ptr + adjusted;
}

fn alloc(ctx: *anyopaque, n: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
    const self: *Arena = @ptrCast(@alignCast(ctx));
    _ = return_address;
    return self.bump(n, alignment) catch null;
}

fn resize(ctx: *anyopaque, buf: []u8, alignment: Alignment, new_size: usize, return_address: usize) bool {
    const self: *Arena = @ptrCast(@alignCast(ctx));
    _ = alignment;
    _ = return_address;
    assert(@inComptime() or self.ownsSlice(buf));

    if (!self.isLastAllocation(buf)) {
        if (new_size > buf.len) return false;
        return true;
    }

    if (new_size <= buf.len) {
        self.used -= buf.len - new_size;
        return true;
    }

    const add = new_size - buf.len;
    if (add + self.used > self.memory.len) return false;

    self.backing.commitTo(self.base_offset + self.used + add) catch return false;
    self.used += add;
    return true;
}

fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, return_address: usize) ?[*]u8 {
    return if (resize(ctx, memory, alignment, new_len, return_address)) memory.ptr else null;
}

fn free(ctx: *anyopaque, buf: []u8, alignment: Alignment, return_address: usize) void {
    const self: *Arena = @ptrCast(@alignCast(ctx));
    _ = alignment;
    _ = return_address;
    assert(@inComptime() or self.ownsSlice(buf));

    if (self.isLastAllocation(buf)) {
        self.used -= buf.len;
    }
}

const testing = std.testing;

test "Arena main and scratch are independent" {
    const page_size = std.heap.pageSize();
    var vm = try VirtualMemory.init(4 * page_size, page_size);
    defer vm.deinit();

    var arena = init(&vm);
    var scratch = arena.getScratch();

    _ = try arena.allocator().alloc(u8, 64);
    _ = try scratch.allocator().alloc(u8, 128);

    try testing.expectEqual(@as(usize, 64), arena.queryUsed());
    scratch.clear();
    try testing.expectEqual(@as(usize, 64), arena.queryUsed());
}
