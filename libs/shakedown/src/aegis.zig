//! Porting layer for the pinned shakedown snapshot: the few aegis scalar and
//! synchronization types its FaultIo closure uses, implemented with std.
//! Upstream aegis stays outside this package; none of its scheduler or atomics
//! policy is imported.
const std = @import("std");
const Io = std.Io;
const Order = std.lang.AtomicOrder;

pub const units = @This();
pub const id = @This();

pub const assert = struct {
    pub fn invariant(ok: bool, message: []const u8) void {
        if (!ok) @panic(message);
    }
};

fn Cell(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .@"enum" => |info| info.tag_type,
        .pointer => T,
        .optional => |optional| switch (@typeInfo(optional.child)) {
            .pointer => T,
            else => @compileError("an atomic holds an enum or a single-item pointer"),
        },
        else => @compileError("an atomic holds an enum or a single-item pointer"),
    };
}

fn isPointer(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => true,
        .optional => |optional| switch (@typeInfo(optional.child)) {
            .pointer => true,
            else => false,
        },
        else => false,
    };
}

fn raw(comptime T: type, value: T) Cell(T) {
    if (comptime isPointer(T)) return value;
    return @backingInt(value);
}

fn cooked(comptime T: type, value: Cell(T)) T {
    if (comptime isPointer(T)) return value;
    return @fromBackingInt(value);
}

pub fn Count(comptime Tag: type, comptime Repr: type) type {
    _ = Tag;
    return enum(Repr) {
        _,
        pub fn fromRaw(value: Repr) @This() {
            return @fromBackingInt(value);
        }
        pub fn raw(self: @This()) Repr {
            return @backingInt(self);
        }
        pub fn eql(self: @This(), other: @This()) bool {
            return @backingInt(self) == @backingInt(other);
        }
        pub fn compare(self: @This(), other: @This()) std.math.Order {
            return std.math.order(@backingInt(self), @backingInt(other));
        }
        pub fn add(self: @This(), other: @This()) error{Overflow}!@This() {
            const sum = @addWithOverflow(@backingInt(self), @backingInt(other));
            if (sum[1] != 0) return error.Overflow;
            return fromRaw(sum[0]);
        }
        pub fn sub(self: @This(), other: @This()) error{Overflow}!@This() {
            const difference = @subWithOverflow(@backingInt(self), @backingInt(other));
            if (difference[1] != 0) return error.Overflow;
            return fromRaw(difference[0]);
        }
    };
}

pub fn Id(comptime Tag: type, comptime Repr: type) type {
    _ = Tag;
    return enum(Repr) {
        _,
        pub fn fromRaw(value: Repr) @This() {
            return @fromBackingInt(value);
        }
        pub fn raw(self: @This()) Repr {
            return @backingInt(self);
        }
        pub fn eql(self: @This(), other: @This()) bool {
            return @backingInt(self) == @backingInt(other);
        }
        pub fn compare(self: @This(), other: @This()) std.math.Order {
            return std.math.order(@backingInt(self), @backingInt(other));
        }
    };
}

pub fn Counter(comptime Tag: type, comptime Repr: type) type {
    return struct {
        last: Repr,
        pub fn init(last: Repr) @This() {
            return .{ .last = last };
        }
        pub fn next(self: *@This()) !Id(Tag, Repr) {
            if (self.last == std.math.maxInt(Repr)) return error.IdExhausted;
            self.last += 1;
            return Id(Tag, Repr).fromRaw(self.last);
        }
    };
}

pub fn Atomic(comptime T: type) type {
    return struct {
        cell: std.atomic.Value(Cell(T)),

        pub fn init(value: T) @This() {
            return .{ .cell = std.atomic.Value(Cell(T)).init(raw(T, value)) };
        }
        pub fn load(self: *const @This(), comptime order: Order) T {
            return cooked(T, self.cell.load(order));
        }
        pub fn store(self: *@This(), value: T, comptime order: Order) void {
            self.cell.store(raw(T, value), order);
        }
        pub fn fetchAddWrapping(self: *@This(), delta: T, comptime order: Order) T {
            return cooked(T, self.cell.fetchAdd(raw(T, delta), order));
        }
        pub fn fetchSubWrapping(self: *@This(), delta: T, comptime order: Order) T {
            return cooked(T, self.cell.fetchSub(raw(T, delta), order));
        }
        pub fn cmpxchgWeak(self: *@This(), expected: T, new: T, comptime success: Order, comptime failure: Order) ?T {
            const found = self.cell.cmpxchgWeak(raw(T, expected), raw(T, new), success, failure);
            if (found) |value| return cooked(T, value);
            return null;
        }
        pub fn wait(self: *const @This(), io: Io, expected: T) Io.Cancelable!void {
            return io.futexWait(Cell(T), &self.cell.raw, raw(T, expected));
        }
    };
}

pub fn BlockingGuarded(comptime T: type) type {
    return struct {
        const Self = @This();
        mutex: Io.Mutex = .init,
        data: T,

        pub fn init(value: T) Self {
            return .{ .data = value };
        }
        pub fn acquireUncancelable(self: *Self, io: Io) Guard {
            self.mutex.lockUncancelable(io);
            return .{ .owner = self };
        }
        pub fn teardown(self: *Self) *T {
            std.debug.assert(self.mutex.state.load(.monotonic) == .unlocked);
            return &self.data;
        }
        pub const Guard = struct {
            owner: *Self,
            pub fn value(guard: *const Guard) *T {
                return &guard.owner.data;
            }
            pub fn deinit(guard: *Guard, io: Io) void {
                guard.owner.mutex.unlock(io);
                guard.* = undefined;
            }
        };
    };
}
