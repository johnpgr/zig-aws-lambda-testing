//! Temporary sub-lifetime on an existing `Arena` (`ArenaTempBegin` / `ArenaTempEnd`).
//!
//! Save a checkpoint, allocate through `allocator()` (which uses the wrapped
//! arena), then call `end` to bulk-free everything allocated in the scope.
//!
/// For a sibling scratch arena used alongside a persistent arena, use
/// `Arena.beginScratch` instead — that is the `GetScratch` pattern.
const Scratch = @This();

const Arena = @import("Arena.zig");
const std = @import("std");
const Allocator = std.mem.Allocator;

arena: *Arena,
pos: usize,

/// Equivalent to `ArenaTempBegin(arena)`.
pub fn begin(arena: *Arena) Scratch {
    return .{
        .arena = arena,
        .pos = arena.getPos(),
    };
}

/// Equivalent to `ArenaTempEnd(temp)`.
pub fn end(self: Scratch) void {
    self.arena.restore(self.pos);
}

pub fn arenaPtr(self: Scratch) *Arena {
    return self.arena;
}

pub fn checkpointPos(self: Scratch) usize {
    return self.pos;
}

/// Allocates on the wrapped arena. Call `end` to rewind past these allocations.
pub fn allocator(self: *Scratch) Allocator {
    return self.arena.allocator();
}

const testing = std.testing;

test "Scratch begin/end on arena" {
    const page_size = std.heap.pageSize();
    var vm = try @import("VirtualMemory.zig").init(2 * page_size, page_size);
    defer vm.deinit();

    var arena = Arena.init(&vm);
    const persistent = try arena.allocator().alloc(u8, 32);

    var temp = Scratch.begin(&arena);
    _ = try temp.allocator().alloc(u8, 64);
    try testing.expect(arena.queryUsed() > persistent.len);

    temp.end();
    try testing.expectEqual(persistent.len, arena.queryUsed());
    try testing.expect(arena.ownsSlice(persistent));
}

test "Scratch allocator usable with defer end" {
    const page_size = std.heap.pageSize();
    var vm = try @import("VirtualMemory.zig").init(2 * page_size, page_size);
    defer vm.deinit();

    var arena = Arena.init(&vm);

    var temp = Scratch.begin(&arena);
    defer temp.end();

    var slice = try temp.allocator().alloc(u8, 16);
    try testing.expect(temp.allocator().resize(slice, 48));
    slice = slice.ptr[0..48];
    try testing.expectEqual(@as(usize, 48), arena.queryUsed());

    temp.end();
    try testing.expectEqual(@as(usize, 0), arena.queryUsed());
}
