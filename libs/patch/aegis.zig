//! Narrow local stand-in for the scalar contracts parallax imports from
//! `pedronaugusto/aegis`: the donor pins aegis 0.2.4 for checked integers,
//! distinct id and unit domains, always-on assertions and one atomic cell.
//! The repository does not carry aegis; these are the parts parallax calls,
//! kept in this file so the imported sources stay byte-for-byte unmodified.
const std = @import("std");

pub const assert = struct {
    pub fn invariant(condition: bool, comptime message: []const u8) void {
        if (!condition) @panic(message);
    }

    pub inline fn never(comptime message: []const u8) noreturn {
        @panic(message);
    }
};

pub const int = struct {
    pub const CastError = error{Overflow};

    pub inline fn cast(comptime Target: type, source: anytype) error{Overflow}!Target {
        return std.math.cast(Target, source) orelse error.Overflow;
    }

    pub fn Checked(comptime Repr: type) type {
        return struct {
            const Self = @This();
            value: Repr,

            pub inline fn init(value: Repr) Self {
                return .{ .value = value };
            }
            pub inline fn raw(self: Self) Repr {
                return self.value;
            }
            pub inline fn compare(self: Self, other: Self) std.math.Order {
                return std.math.order(self.value, other.value);
            }
            pub inline fn add(self: Self, rhs: Repr) error{ Overflow, Underflow }!Self {
                const result = @addWithOverflow(self.value, rhs);
                if (result[1] != 0) return if (@typeInfo(Repr).int.signedness == .signed and rhs < 0) error.Underflow else error.Overflow;
                return init(result[0]);
            }
            pub inline fn sub(self: Self, rhs: Repr) error{ Overflow, Underflow }!Self {
                const result = @subWithOverflow(self.value, rhs);
                if (result[1] != 0) return if (@typeInfo(Repr).int.signedness == .signed and rhs > 0) error.Underflow else error.Overflow;
                return init(result[0]);
            }
            pub inline fn mul(self: Self, rhs: Repr) error{ Overflow, Underflow }!Self {
                const result = @mulWithOverflow(self.value, rhs);
                if (result[1] != 0) return if (@typeInfo(Repr).int.signedness == .signed and ((self.value < 0) != (rhs < 0))) error.Underflow else error.Overflow;
                return init(result[0]);
            }
        };
    }
};

pub const units = struct {
    pub fn Count(comptime Tag: type, comptime Repr: type) type {
        return enum(Repr) {
            const Self = @This();
            pub const Domain = Tag;
            _,
            pub inline fn fromRaw(value: Repr) Self {
                return @enumFromInt(value);
            }
            pub inline fn raw(self: Self) Repr {
                return @intFromEnum(self);
            }
            pub inline fn eql(self: Self, other: Self) bool {
                return self.raw() == other.raw();
            }
            pub inline fn compare(self: Self, other: Self) std.math.Order {
                return std.math.order(self.raw(), other.raw());
            }
            pub inline fn add(self: Self, rhs: Self) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).add(rhs.raw())).raw());
            }
            pub inline fn sub(self: Self, rhs: Self) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).sub(rhs.raw())).raw());
            }
            pub inline fn mul(self: Self, rhs: Repr) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).mul(rhs)).raw());
            }
            pub inline fn convert(self: Self, comptime Target: type) Count(Tag, Target) {
                return Count(Tag, Target).fromRaw(@intCast(self.raw()));
            }
        };
    }

    pub fn Bytes(comptime Repr: type) type {
        return enum(Repr) {
            const Self = @This();
            _,
            pub inline fn fromRaw(value: Repr) Self {
                return @enumFromInt(value);
            }
            pub inline fn raw(self: Self) Repr {
                return @intFromEnum(self);
            }
            pub inline fn eql(self: Self, other: Self) bool {
                return self.raw() == other.raw();
            }
            pub inline fn compare(self: Self, other: Self) std.math.Order {
                return std.math.order(self.raw(), other.raw());
            }
            pub inline fn add(self: Self, rhs: Self) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).add(rhs.raw())).raw());
            }
            pub inline fn sub(self: Self, rhs: Self) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).sub(rhs.raw())).raw());
            }
            pub inline fn mul(self: Self, rhs: Repr) error{ Overflow, Underflow }!Self {
                return fromRaw((try int.Checked(Repr).init(self.raw()).mul(rhs)).raw());
            }
        };
    }
};

pub const id = struct {
    pub fn Id(comptime Tag: type, comptime Repr: type) type {
        return enum(Repr) {
            const Self = @This();
            pub const Domain = Tag;
            _,
            pub inline fn fromRaw(value: Repr) Self {
                return @enumFromInt(value);
            }
            pub inline fn raw(self: Self) Repr {
                return @intFromEnum(self);
            }
            pub inline fn eql(self: Self, other: Self) bool {
                return self.raw() == other.raw();
            }
            pub inline fn compare(self: Self, other: Self) std.math.Order {
                return std.math.order(self.raw(), other.raw());
            }
            pub inline fn raws(ids: []const Self) []const Repr {
                return @ptrCast(ids);
            }
        };
    }
};

pub fn Atomic(comptime T: type) type {
    const Repr = switch (@typeInfo(T)) {
        .@"enum" => |info| info.tag_type,
        else => @compileError("the local aegis cell holds an enum with an integer backing"),
    };
    return struct {
        const Self = @This();
        cell: std.atomic.Value(Repr),

        pub fn init(value: T) Self {
            return .{ .cell = .init(@intFromEnum(value)) };
        }
        pub inline fn load(self: *const Self, order: std.lang.AtomicOrder) T {
            return @enumFromInt(self.cell.load(order));
        }
        pub inline fn store(self: *Self, value: T, order: std.lang.AtomicOrder) void {
            self.cell.store(@intFromEnum(value), order);
        }
        pub inline fn swap(self: *Self, value: T, order: std.lang.AtomicOrder) T {
            return @enumFromInt(self.cell.swap(@intFromEnum(value), order));
        }
    };
}
