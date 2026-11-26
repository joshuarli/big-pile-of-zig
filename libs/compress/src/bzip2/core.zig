//! Pure Zig bzip2 compressor/decompressor implementation.
//!
//! Based on the bzip2 format specification. This is a clean-room implementation
//! of the algorithm, not a direct port of the C code.
//!
//! The bzip2 format uses:
//! - Burrows-Wheeler Transform (BWT) for block sorting
//! - Move-To-Front (MTF) encoding for symbol locality
//! - Huffman coding for entropy compression
//! - Run-Length Encoding (RLE) for repeated symbols
//!
//! Thread Safety: This implementation is thread-safe. Each Decompressor/Compressor
//! instance is independent and can be used from different threads. The algorithm
//! uses no global state.
//!
//! ## License
//!
//! This is a clean-room implementation based on the publicly documented bzip2
//! format specification. The bzip2 algorithm and format were created by Julian
//! Seward and are covered by a BSD-style license.
//!
//! Original bzip2 license notice:
//!
//!   bzip2/libbzip2 version 1.0.6 of 6 September 2010
//!   Copyright (C) 1996-2010 Julian R Seward <jseward@bzip.org>
//!
//!   This program, "bzip2", the associated library "libbzip2", and all
//!   documentation, are copyright (C) 1996-2010 Julian R Seward. All rights
//!   reserved.
//!
//!   Redistribution and use in source and binary forms, with or without
//!   modification, are permitted provided that the following conditions are met:
//!
//!   1. Redistributions of source code must retain the above copyright notice,
//!      this list of conditions and the following disclaimer.
//!
//!   2. The origin of this software must not be misrepresented; you must not
//!      claim that you wrote the original software. If you use this software
//!      in a product, an acknowledgment in the product documentation would be
//!      appreciated but is not required.
//!
//!   3. Altered source versions must be plainly marked as such, and must not
//!      be misrepresented as being the original software.
//!
//!   4. The name of the author may not be used to endorse or promote products
//!      derived from this software without specific prior written permission.
//!
//! Note: This Zig implementation is an independent clean-room implementation
//! based on the format specification, not a derivative of the original C code.

const std = @import("std");
const fastmem = @import("fastmem");
const repeat = @import("../repeat.zig");
fn fills(comptime T: type, comptime value: T, comptime n: usize) [n]T {
    @setEvalBranchQuota(1_000_000);
    return repeat.repeatArray(T, &.{value}, n).*;
}

const Allocator = std.mem.Allocator;
const assert = std.debug.assert;

// ============ Constants ============

/// Magic bytes for bzip2 stream header: "BZh"
pub const STREAM_MAGIC = [3]u8{ 'B', 'Z', 'h' };

/// Block header magic: 0x314159265359 (digits of pi)
pub const BLOCK_MAGIC: u48 = 0x314159265359;

/// Stream footer magic: 0x177245385090 (sqrt(pi) digits)
pub const FOOTER_MAGIC: u48 = 0x177245385090;

/// Maximum block size (900KB for level 9)
pub const MAX_BLOCK_SIZE: usize = 900_000;
/// Block size unit in bytes (100KB per level)
pub const BLOCK_SIZE_UNIT: usize = 100_000;

/// Maximum number of Huffman groups
pub const MAX_GROUPS: usize = 6;

/// Maximum number of selectors
pub const MAX_SELECTORS: usize = 18002;

/// Maximum alphabet size (256 bytes + 2 special symbols RUNA/RUNB)
pub const MAX_ALPHA_SIZE: usize = 258;

/// Number of symbols per selector group
pub const GROUP_SIZE: usize = 50;

/// Maximum Huffman code length
pub const MAX_CODE_LEN: usize = 20;

/// Minimum Huffman code length
pub const MIN_CODE_LEN: usize = 1;

/// Upper bound on the RUNA/RUNB positional weight (same limit as reference
/// bzip2's `N >= 2*1024*1024` data-error check); exceeding it means corrupt input.
const MAX_RUN_POWER: u32 = 2 * 1024 * 1024;

// ============ Error Types ============

pub const Error = error{
	InvalidMagic,
	InvalidBlockSize,
	InvalidBlockHeader,
	InvalidFooter,
	CorruptData,
	HuffmanOverflow,
	InvalidSelector,
	BlockCrcMismatch,
	StreamCrcMismatch,
	UnexpectedEof,
	OutputOverflow,
	OutOfMemory,
	InvalidBwtIndex,
	/// The input reader returned an error other than end-of-stream.
	ReadFailed,
	/// The output writer failed.
	WriteFailed,
	/// Bytes follow a complete stream and do not begin a valid stream header.
	/// Diagnostics.trailing gives their offset, length and shape.
	TrailingData,
};

pub const CompressOptions = struct {
    /// Block-size level, 1..9. Each level is 100 KB per block.
    level: u4 = 9,
    /// Write one independent stream per block instead of a single stream.
    concatenated: bool = false,

    pub fn blockSizeBytes(self: CompressOptions) Error!usize {
        if (self.level < 1 or self.level > 9) return Error.InvalidBlockSize;
        return @as(usize, self.level) * BLOCK_SIZE_UNIT;
    }
};

pub const DecompressOptions = struct {};

// ============ CRC32 for bzip2 ============

/// bzip2 uses a specific CRC32 polynomial (same as used by Ethernet)
/// but processes bits MSB-first and uses 0xFFFFFFFF as initial value.
pub const Crc32Bzip2 = struct {
	crc: u32,

	const POLY: u32 = 0x04C11DB7;

	// Precomputed lookup table for the bzip2 CRC32
	const table: [256]u32 = blk: {
		@setEvalBranchQuota(3000);
		var t: [256]u32 = undefined;
		for (0..256) |i| {
			var c: u32 = @as(u32, @intCast(i)) << 24;
			for (0..8) |_| {
				if (c & 0x80000000 != 0) {
					c = (c << 1) ^ POLY;
				} else {
					c = c << 1;
				}
			}
			t[i] = c;
		}
		break :blk t;
	};

	pub fn init() Crc32Bzip2 {
		return .{ .crc = 0xFFFFFFFF };
	}

	pub fn update(self: *Crc32Bzip2, byte: u8) void {
		const idx = ((self.crc >> 24) ^ byte) & 0xFF;
		self.crc = (self.crc << 8) ^ table[idx];
	}

	pub fn updateSlice(self: *Crc32Bzip2, data: []const u8) void {
		for (data) |byte| {
			self.update(byte);
		}
	}

	pub fn final(self: Crc32Bzip2) u32 {
		return self.crc ^ 0xFFFFFFFF;
	}
};

fn readAny(reader: *std.Io.Reader, buffer: []u8) Error!usize {
	return reader.readSliceShort(buffer) catch Error.ReadFailed;
}

fn encodedLenForRun(run_len: usize) usize {
	if (run_len == 0) return 0;
	if (run_len >= 4) return 5;
	return run_len;
}

// ============ Bit Reader (Generic) ============

/// Bytes pulled from the source per refill. A `read`-style source (an
/// unbuffered file handle) then costs one call per refill instead of per byte.
const BIT_READER_REFILL_BYTES = 4096;

/// Generic bit reader that reads bits MSB first (bzip2 convention). Source
/// bytes are fetched in chunks into `pending`; `bytes_read` counts only bytes
/// moved into the bit buffer, so `bitPosition` stays exact while the source
/// runs ahead (decoding consumes the source to EOF anyway, to look for a
/// concatenated stream).
pub fn BitReader(comptime ReaderType: type) type {
	return struct {
		const Self = @This();

		reader: ReaderType,
		buffer: u64, // Use u64 to handle up to 32 bit reads
		bits_in_buffer: u6, // u6 can hold 0-63
		bytes_read: u64,
		pending: [BIT_READER_REFILL_BYTES]u8 = undefined,
		pending_pos: usize = 0,
		pending_len: usize = 0,

		pub fn init(reader: ReaderType) Self {
			return .{
				.reader = reader,
				.buffer = 0,
				.bits_in_buffer = 0,
				.bytes_read = 0,
			};
		}

		/// Absolute input position, in bits, of the next unconsumed bit.
		pub fn bitPosition(self: *const Self) u64 {
			return self.bytes_read * 8 - self.bits_in_buffer;
		}

		/// Shift whole bytes into the bit buffer until it holds at least n bits.
		inline fn fill(self: *Self, n: u6) Error!void {
			while (self.bits_in_buffer < n) {
				if (self.pending_pos == self.pending_len) {
					const got = readAny(self.reader, &self.pending) catch return Error.ReadFailed;
					if (got == 0) return Error.UnexpectedEof;
					self.pending_pos = 0;
					self.pending_len = got;
				}
				self.buffer = (self.buffer << 8) | self.pending[self.pending_pos];
				self.pending_pos += 1;
				self.bytes_read += 1;
				self.bits_in_buffer += 8;
			}
		}

		/// Read n bits (up to 32) from the stream
		pub fn readBits(self: *Self, comptime n: u6) Error!u32 {
			try self.fill(n);

			self.bits_in_buffer -= n;
			const shift: u6 = self.bits_in_buffer;
			const mask: u64 = (@as(u64, 1) << n) - 1;
			return @truncate((self.buffer >> shift) & mask);
		}

		/// Read a variable number of bits (up to 32)
		pub fn readBitsVar(self: *Self, n: u6) Error!u32 {
			try self.fill(n);

			self.bits_in_buffer -= n;
			const shift: u6 = self.bits_in_buffer;
			const mask: u64 = (@as(u64, 1) << n) - 1;
			return @truncate((self.buffer >> shift) & mask);
		}

		pub fn alignToByte(self: *Self) void {
			const rem: u6 = @intCast(self.bits_in_buffer & 7);
			if (rem == 0) return;
			self.bits_in_buffer -= rem;
			self.buffer >>= rem;
		}

		/// Read a single bit
		pub fn readBit(self: *Self) Error!u1 {
			return @truncate(try self.readBits(1));
		}

		/// Peek at next n bits without consuming them (n must be <= 32)
		pub fn peekBits(self: *Self, n: u6) Error!u32 {
			try self.fill(n);
			const shift: u6 = self.bits_in_buffer - n;
			const mask: u64 = (@as(u64, 1) << n) - 1;
			return @truncate((self.buffer >> shift) & mask);
		}

		/// Skip n bits (must have been previously peeked/ensured in buffer)
		pub fn skipBits(self: *Self, n: u6) void {
			self.bits_in_buffer -= n;
		}
	};
}

// ============ Huffman Table ============

const HUFF_FAST_BITS = 10;
const HUFF_FAST_SIZE = 1 << HUFF_FAST_BITS;

const HuffmanTable = struct {
	// Limits for each code length
	limits: [MAX_CODE_LEN + 2]u32,
	// Base values for decoding
	bases: [MAX_CODE_LEN + 2]u32,
	// Permutation table
	perms: [MAX_ALPHA_SIZE]u16,
	// Fast lookup table: decode codes up to HUFF_FAST_BITS in O(1)
	fast_symbols: [HUFF_FAST_SIZE]u16,
	fast_lengths: [HUFF_FAST_SIZE]u8,

	pub fn init() HuffmanTable {
		return .{
			.limits = fills(u32, 0, (MAX_CODE_LEN + 2)),
			.bases = fills(u32, 0, (MAX_CODE_LEN + 2)),
			.perms = fills(u16, 0, MAX_ALPHA_SIZE),
			.fast_symbols = fills(u16, 0, HUFF_FAST_SIZE),
			.fast_lengths = fills(u8, 0, HUFF_FAST_SIZE),
		};
	}

	/// Build decoding tables from code lengths
	pub fn build(self: *HuffmanTable, lengths: []const u8, num_symbols: usize) Error!void {
		if (num_symbols == 0) return;

		// Count codes of each length
		var count: [MAX_CODE_LEN + 1]u32 = fills(u32, 0, (MAX_CODE_LEN + 1));
		var min_len: usize = MAX_CODE_LEN;
		var max_len: usize = 0;

		for (lengths[0..num_symbols]) |len| {
			if (len == 0) continue;
			if (len > MAX_CODE_LEN) return Error.HuffmanOverflow;
			count[len] += 1;
			if (len < min_len) min_len = len;
			if (len > max_len) max_len = len;
		}

		// Compute base codes and limits for each length
		// base[len] = first code at this length
		// limit[len] = first invalid code at this length (one past the last valid code)
		var code: u32 = 0;
		for (1..MAX_CODE_LEN + 1) |len| {
			self.bases[len] = code;
			self.limits[len] = code + count[len]; // First invalid code at this length
			code = (code + count[len]) << 1; // Shift for next length
		}
		self.limits[MAX_CODE_LEN + 1] = std.math.maxInt(u32);

		// Build permutation table (map code to symbol)
		// Symbols are stored in canonical order: first all length-1 symbols, then length-2, etc.
		var perm_idx: usize = 0;
		for (1..MAX_CODE_LEN + 1) |len| {
			for (0..num_symbols) |sym| {
				if (lengths[sym] == len) {
					self.perms[perm_idx] = @intCast(sym);
					perm_idx += 1;
				}
			}
		}

		// Build fast lookup table for codes up to HUFF_FAST_BITS
		fastmem.set(u8, &self.fast_lengths, 0);
		var perm_base: usize = 0;
		for (1..@min(HUFF_FAST_BITS + 1, max_len + 1)) |len| {
			const base_code = self.bases[len];
			const num_codes = self.limits[len] - base_code;
			const pad_bits = HUFF_FAST_BITS - len;

			for (0..num_codes) |c| {
				const canonical_code = base_code + @as(u32, @intCast(c));
				const sym = self.perms[perm_base + c];
				// Fill all entries with this code prefix
				const entry_base = canonical_code << @intCast(pad_bits);
				const num_entries = @as(u32, 1) << @intCast(pad_bits);
				for (0..num_entries) |suffix| {
					const entry = entry_base + @as(u32, @intCast(suffix));
					if (entry < HUFF_FAST_SIZE) {
						self.fast_symbols[entry] = sym;
						self.fast_lengths[entry] = @intCast(len);
					}
				}
			}
			perm_base += num_codes;
		}
	}

	/// Decode one symbol from bit reader
	pub fn decode(self: *const HuffmanTable, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!u16 {
		// Fast path: peek HUFF_FAST_BITS and lookup table
		if (bits.peekBits(HUFF_FAST_BITS)) |peek| {
			const fast_len = self.fast_lengths[peek];
			if (fast_len > 0) {
				bits.skipBits(@intCast(fast_len));
				return self.fast_symbols[peek];
			}
			// Code is longer than HUFF_FAST_BITS, fall through to slow path
		} else |_| {
			// Not enough bits for fast path (near end of stream), fall through
		}

		// Slow path: bit-by-bit decode
		var code: u32 = 0;
		var perm_offset: usize = 0;

		for (1..MAX_CODE_LEN + 1) |len| {
			code = (code << 1) | try bits.readBit();
			if (code < self.limits[len]) {
				const idx = code - self.bases[len];
				return self.perms[perm_offset + idx];
			}
			perm_offset += self.limits[len] - self.bases[len];
		}
		return Error.HuffmanOverflow;
	}
};

// ============ Decompressor ============

pub const Decompressor = struct {
	allocator: Allocator,

	// Block data buffer
	block: []u8,
	block_size: usize,
	// Symbol limit for blocks in the current stream (header digit * 100000),
	// matching reference bzip2's nblock < 100000 * level data-error check.
	block_cap: usize = MAX_BLOCK_SIZE,
	stored_block_crc: u32,

	// BWT state
	bwt_primary_index: u32,
	tt: []u32, // Transformation table

	// Huffman tables (up to 6 groups)
	huffman_tables: [MAX_GROUPS]HuffmanTable,
	num_groups: usize,

	// Selectors
	selectors: []u8,
	num_selectors: usize,

	// Symbol map (which bytes are used in this stream)
	in_use: [256]bool,
	seq_to_unseq: [256]u8,
	num_in_use: usize,

	// Stream state
	stream_crc: u32,
	block_randomized: bool,

	// Output buffer
	output: []u8,
	output_len: usize,

	// Location/phase of the decode in progress; see Diagnostics.
	diag: Diagnostics = .{},

	pub fn init(allocator: Allocator) !Decompressor {
		const block = try allocator.alloc(u8, MAX_BLOCK_SIZE + 1);
		errdefer allocator.free(block);

		const tt = try allocator.alloc(u32, MAX_BLOCK_SIZE + 1);
		errdefer allocator.free(tt);

		const output = try allocator.alloc(u8, MAX_BLOCK_SIZE + 1);
		errdefer allocator.free(output);

		const selectors = try allocator.alloc(u8, MAX_SELECTORS);
		errdefer allocator.free(selectors);

		return .{
			.allocator = allocator,
			.block = block,
			.block_size = 0,
			.stored_block_crc = 0,
			.bwt_primary_index = 0,
			.tt = tt,
			.huffman_tables = fills(HuffmanTable, HuffmanTable.init(), MAX_GROUPS),
			.num_groups = 0,
			.selectors = selectors,
			.num_selectors = 0,
			.in_use = fills(bool, false, 256),
			.seq_to_unseq = fills(u8, 0, 256),
			.num_in_use = 0,
			.stream_crc = 0,
			.block_randomized = false,
			.output = output,
			.output_len = 0,
		};
	}

	pub fn deinit(self: *Decompressor) void {
		self.allocator.free(self.block);
		self.allocator.free(self.tt);
		self.allocator.free(self.output);
		self.allocator.free(self.selectors);
		self.* = undefined;
	}

	/// Decompress bzip2 data from reader to writer
	pub fn decompress(self: *Decompressor, reader: *std.Io.Reader, writer: *std.Io.Writer) Error!void {
		return self.decompressInternal(reader, writer, true);
	}

	/// Decompress bzip2 data from reader to writer, optionally checking CRC
	pub fn decompressInternal(self: *Decompressor, reader: *std.Io.Reader, writer: *std.Io.Writer, check_crc: bool) Error!void {
		const ReaderType = @TypeOf(reader);
		var bits = BitReader(ReaderType).init(reader);
		self.diag = .{};
		self.decodeStreams(ReaderType, &bits, writer, check_crc) catch |err| {
			self.diag.bit_offset = bits.bitPosition();
			return err;
		};
		self.diag.bit_offset = bits.bitPosition();
	}

	/// Decode concatenated streams, keeping `self.diag` pointed at the current
	/// stream, block and phase so a failure can be located afterwards.
	fn decodeStreams(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType), writer: *std.Io.Writer, check_crc: bool) Error!void {
		var seen_stream = false;

		while (true) {
			self.diag.phase = .stream_header;
			self.diag.stream_index = self.diag.streams;
			self.diag.stream_start_bit = bits.bitPosition();
			self.diag.block_index = 0;
			self.diag.block_start_bit = null;

			var header: [4]u8 = undefined;
			var i: usize = 0;
			while (i < header.len) : (i += 1) {
				const byte_val = bits.readBits(8) catch |err| {
					if (err == Error.UnexpectedEof) {
						// A clean end is EOF exactly between streams; a partial
						// next header is trailing data the caller must see.
						if (!seen_stream) return Error.UnexpectedEof;
						if (i > 0) return self.trailingData(ReaderType, bits, header[0..i]);
						return;
					}
					return err;
				};
				header[i] = @intCast(byte_val);
			}

			const level = header[3];
			const header_valid = std.mem.eql(u8, header[0..3], &STREAM_MAGIC) and level >= '1' and level <= '9';
			if (!header_valid and seen_stream) return self.trailingData(ReaderType, bits, &header);
			seen_stream = true;

			// Validate magic
			if (!std.mem.eql(u8, header[0..3], &STREAM_MAGIC)) {
				return Error.InvalidMagic;
			}

			// Validate block size digit ('1' - '9')
			if (level < '1' or level > '9') {
				return Error.InvalidBlockSize;
			}
			self.block_cap = @as(usize, level - '0') * BLOCK_SIZE_UNIT;

			// Reset stream CRC
			self.stream_crc = 0;

			// Process blocks until footer
			while (true) {
				self.diag.phase = .block_header;
				self.diag.block_start_bit = bits.bitPosition();

				// Read 48-bit block/footer magic
				const magic_high: u48 = try bits.readBits(24);
				const magic_low: u48 = try bits.readBits(24);
				const magic: u48 = (magic_high << 24) | magic_low;

				if (magic == FOOTER_MAGIC) {
					self.diag.phase = .stream_footer;
					self.diag.block_start_bit = null;
					const stored_stream_crc = try bits.readBits(32);
					if (check_crc and stored_stream_crc != self.stream_crc) {
						self.diag.stored_crc = stored_stream_crc;
						self.diag.computed_crc = self.stream_crc;
						return Error.StreamCrcMismatch;
					}
					break;
				}

				if (magic != BLOCK_MAGIC) {
					return Error.InvalidBlockHeader;
				}

				// Process block
				try self.readBlock(ReaderType, bits);
				_ = try self.decodeBlockInternal(check_crc, writer);


				// Update stream CRC (rotate left by 1 and XOR with block CRC)
				self.stream_crc = ((self.stream_crc << 1) | (self.stream_crc >> 31)) ^ self.stored_block_crc;
				self.diag.blocks += 1;
				self.diag.block_index += 1;
				self.diag.window_start_bit = self.diag.block_start_bit.?;
			}

			self.diag.streams += 1;
			bits.alignToByte();
			self.diag.window_start_bit = bits.bitPosition();
		}
	}

	/// Measure the bytes after the last complete stream (HEAD is what was read
	/// of the would-be header) by draining the reader to its end, record their
	/// extent and shape in diagnostics, and return TrailingData. Memory stays
	/// constant however long the trailing data is.
	fn trailingData(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType), head: []const u8) Error {
		var length: u64 = head.len;
		var all_zero = std.mem.allEqual(u8, head, 0);
		while (true) {
			const byte_val = bits.readBits(8) catch |err| {
				if (err == Error.UnexpectedEof) break;
				return err;
			};
			length += 1;
			if (byte_val != 0) all_zero = false;
		}
		const prefix = @min(head.len, STREAM_MAGIC.len);
		self.diag.trailing = .{
			.offset = self.diag.stream_start_bit / 8,
			.length = length,
			.all_zero = all_zero,
			.starts_with_partial_header = std.mem.eql(u8, head[0..prefix], STREAM_MAGIC[0..prefix]),
		};
		return Error.TrailingData;
	}

	fn readBlock(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!void {
		// Block CRC (32 bits)
		self.stored_block_crc = try bits.readBits(32);

		// Randomized flag (1 bit) - rarely used
		self.block_randomized = (try bits.readBit()) == 1;

		// BWT primary index (24 bits)
		self.bwt_primary_index = try bits.readBits(24);

		// Read symbol bitmap
		self.diag.phase = .symbol_map;
		try self.readSymbolMap(ReaderType, bits);

		self.diag.phase = .selectors;

		// Number of Huffman groups (3 bits)
		self.num_groups = try bits.readBits(3);
		if (self.num_groups < 2 or self.num_groups > MAX_GROUPS) {
			return Error.CorruptData;
		}

		// Number of selectors (15 bits)
		self.num_selectors = try bits.readBits(15);
		if (self.num_selectors == 0) {
			return Error.CorruptData;
		}

		// Read selectors (MTF encoded)
		try self.readSelectors(ReaderType, bits);

		// Read Huffman code lengths and build tables
		self.diag.phase = .huffman_tables;
		try self.readHuffmanTrees(ReaderType, bits);

		// Decode compressed data
		self.diag.phase = .symbol_data;
		try self.readCompressedData(ReaderType, bits);
	}

	fn readSymbolMap(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!void {
		// First level: 16-bit bitmap of which 16-symbol groups are used
		const group_bitmap: u16 = @truncate(try bits.readBits(16));

		self.num_in_use = 0;
		fastmem.set(bool, &self.in_use, false);

		for (0..16) |group_idx| {
			if (group_bitmap & (@as(u16, 0x8000) >> @intCast(group_idx)) != 0) {
				// This group of 16 symbols has a second-level bitmap
				const sym_bitmap: u16 = @truncate(try bits.readBits(16));
				for (0..16) |sym_idx| {
					if (sym_bitmap & (@as(u16, 0x8000) >> @intCast(sym_idx)) != 0) {
						const sym = group_idx * 16 + sym_idx;
						self.in_use[sym] = true;
						self.seq_to_unseq[self.num_in_use] = @intCast(sym);
						self.num_in_use += 1;
					}
				}
			}
		}

		// With no byte values in use there is nothing a block could decode to
		// (and EOB would collide with RUNB), so the map itself is corrupt.
		if (self.num_in_use == 0) return Error.CorruptData;
	}

	fn readSelectors(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!void {
		// MTF state for selector decoding
		var mtf: [MAX_GROUPS]u8 = undefined;
		for (0..self.num_groups) |i| {
			mtf[i] = @intCast(i);
		}

		// Read MTF-encoded selectors
		for (0..self.num_selectors) |i| {
			// Count unary-coded selector index
			var j: usize = 0;
			while (try bits.readBit() == 1) {
				j += 1;
				if (j >= self.num_groups) {
					return Error.InvalidSelector;
				}
			}

			// MTF decode
			const selected = mtf[j];
			// Move to front
			while (j > 0) : (j -= 1) {
				mtf[j] = mtf[j - 1];
			}
			mtf[0] = selected;

			// The 15-bit count allows up to 32767 selectors, but a block of at most
			// 900000 symbols needs no more than MAX_SELECTORS. Extra ones are
			// legal and unused: consume them, keep the first MAX_SELECTORS.
			if (i < MAX_SELECTORS) self.selectors[i] = selected;
		}
		self.num_selectors = @min(self.num_selectors, MAX_SELECTORS);
	}

	fn readHuffmanTrees(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!void {
		const alpha_size = self.num_in_use + 2; // +2 for RUNA and RUNB

		for (0..self.num_groups) |group| {
			var lengths: [MAX_ALPHA_SIZE]u8 = fills(u8, 0, MAX_ALPHA_SIZE);

			// Read initial code length (5 bits)
			var curr_len: i32 = @intCast(try bits.readBits(5));

			for (0..alpha_size) |sym| {
				// Adjust length with delta encoding
				while (true) {
					if (curr_len < 1 or curr_len > 20) {
						return Error.HuffmanOverflow;
					}

					// Check for adjustment
					const adjust = try bits.readBit();
					if (adjust == 0) break;

					// Direction: 0 = increment, 1 = decrement
					if (try bits.readBit() == 0) {
						curr_len += 1;
					} else {
						curr_len -= 1;
					}
				}
				lengths[sym] = @intCast(curr_len);
			}

			// Build Huffman table
			try self.huffman_tables[group].build(&lengths, alpha_size);
		}
	}

	fn readCompressedData(self: *Decompressor, comptime ReaderType: type, bits: *BitReader(ReaderType)) Error!void {
		const eob: u16 = @intCast(self.num_in_use + 1); // End of block symbol

		// MTF state for decoding
		var mtf: [256]u8 = undefined;
		for (0..256) |i| {
			mtf[i] = @intCast(i);
		}

		self.block_size = 0;
		var group_pos: usize = 0; // Position within current group of 50 symbols
		var selector_idx: usize = 0;

		// Helper to get current table
		const getTable = struct {
			fn call(d: *Decompressor, sel_idx: usize) Error!*const HuffmanTable {
				if (sel_idx >= d.num_selectors) return Error.CorruptData;
				const table_idx = d.selectors[sel_idx];
				if (table_idx >= d.num_groups) return Error.CorruptData;
				return &d.huffman_tables[table_idx];
			}
		}.call;

		// Helper to advance to next symbol slot
		const advanceSlot = struct {
			fn call(gpos: *usize, sidx: *usize) void {
				gpos.* += 1;
				if (gpos.* >= GROUP_SIZE) {
					gpos.* = 0;
					sidx.* += 1;
				}
			}
		}.call;

		// Helper to decode next symbol
		const decodeNext = struct {
			fn call(d: *Decompressor, gpos: *usize, sidx: *usize, b: *BitReader(ReaderType)) Error!u16 {
				const table = try getTable(d, sidx.*);
				advanceSlot(gpos, sidx);
				return table.decode(ReaderType, b);
			}
		}.call;

		while (true) {
			const sym = try decodeNext(self, &group_pos, &selector_idx, bits);

			if (sym == eob) break;

			if (sym < 2) {
				// RUNA (0) or RUNB (1) - run-length encoded zeros
				// bzip2 uses a bijective base-2 encoding where:
				// - RUNA encodes value 1 at current power
				// - RUNB encodes value 2 at current power
				// The total run length is the sum of these values
				var run_len: u32 = 0;
				var run_power: u32 = 1;
				var current_sym = sym;

				// First symbol initializes the run
				run_len += (current_sym + 1) * run_power;
				run_power <<= 1;

				// Continue reading while we get RUNA/RUNB. A chain longer than
				// MAX_RUN_POWER can only come from corrupt input; rejecting it keeps
				// run_len < 2^23, so the u32 arithmetic can never overflow.
				while (true) {
					current_sym = try decodeNext(self, &group_pos, &selector_idx, bits);
					if (current_sym >= 2) break;
					if (run_power >= MAX_RUN_POWER) return Error.CorruptData;
					run_len += (current_sym + 1) * run_power;
					run_power <<= 1;
				}

				// Output run of MTF[0]
				const byte = self.seq_to_unseq[mtf[0]];
				for (0..run_len) |_| {
					if (self.block_size >= self.block_cap) {
						return Error.OutputOverflow;
					}
					self.block[self.block_size] = byte;
					self.block_size += 1;
				}

				// Now handle the non-RUNA/RUNB symbol we just read
				const next_sym = current_sym;

				// Handle the non-run symbol we just read
				if (next_sym == eob) break;
				if (next_sym >= 2) {
					// In bzip2: symbol 2 = MTF[1], symbol 3 = MTF[2], etc.
					// (RUNA/RUNB implicitly reference MTF[0])
					const idx = next_sym - 1;
					if (idx >= self.num_in_use) return Error.CorruptData;

					const out_byte = mtf[idx];
					// MTF update - shift elements right, move value to front
					std.mem.copyBackwards(u8, mtf[1..@as(usize, idx) + 1], mtf[0..idx]);
					mtf[0] = out_byte;

					if (self.block_size >= self.block_cap) {
						return Error.OutputOverflow;
					}
					self.block[self.block_size] = self.seq_to_unseq[out_byte];
					self.block_size += 1;
				}
			} else {
				// Regular MTF symbol (sym >= 2)
				// In bzip2: symbol 2 = MTF[1], symbol 3 = MTF[2], etc.
				const idx = sym - 1;
				if (idx >= self.num_in_use) return Error.CorruptData;

				const out_byte = mtf[idx];
				// MTF update - shift elements right, move value to front
				std.mem.copyBackwards(u8, mtf[1..@as(usize, idx) + 1], mtf[0..idx]);
				mtf[0] = out_byte;

				if (self.block_size >= self.block_cap) {
					return Error.OutputOverflow;
				}
				self.block[self.block_size] = self.seq_to_unseq[out_byte];
				self.block_size += 1;
			}
		}
	}

	/// Reconstruct the block (inverse BWT, then initial-RLE expansion), stream
	/// its bytes to `writer` and verify the block CRC. Returns the byte count.
	/// Output is written before the CRC can be checked.
	fn decodeBlockInternal(self: *Decompressor, check_crc: bool, writer: *std.Io.Writer) Error!u64 {
		self.diag.phase = .block_reconstruct;
		// No early exit for an empty block: the BWT origin pointer must index
		// into the block, which a zero-length block cannot satisfy, so
		// inverseBwt rejects it (InvalidBwtIndex) instead of skipping the CRC.

		// Build inverse BWT transformation
		try self.buildInverseBwt();

		// Perform inverse BWT to get original data
		try self.inverseBwt();

		// Expand initial RLE (runs of 4+ identical bytes were compressed)
		var crc = Crc32Bzip2.init();
		const emitted = try self.emitInitialRle(writer, &crc);

		// Verify block CRC
		self.diag.phase = .block_crc;
		if (check_crc) {
			const computed = crc.final();
			if (computed != self.stored_block_crc) {
				self.diag.stored_crc = self.stored_block_crc;
				self.diag.computed_crc = computed;
				return Error.BlockCrcMismatch;
			}
		}
		return emitted;
	}

	/// Expand bzip2's initial RLE (four equal bytes, then a count byte of 0-255
	/// further copies) from `self.output` straight to `writer`. Bytes are staged
	/// in `self.block`, which is free once the inverse BWT has run, and fed to
	/// the block CRC per chunk, so memory stays fixed however far runs expand
	/// (one 900k block of runs can expand to ~46 MB).
	fn emitInitialRle(self: *Decompressor, writer: *std.Io.Writer, crc: *Crc32Bzip2) Error!u64 {
		const input = self.output[0..self.output_len];
		const scratch = self.block;
		var fill: usize = 0;
		var emitted: u64 = 0;

		var read_pos: usize = 0;
		while (read_pos < input.len) {
			const byte = input[read_pos];
			read_pos += 1;

			var count: usize = 1;
			if (read_pos + 3 <= input.len and
				input[read_pos] == byte and
				input[read_pos + 1] == byte and
				input[read_pos + 2] == byte)
			{
				read_pos += 3; // Skip the 3 additional copies (total 4)
				if (read_pos >= input.len) return Error.CorruptData;
				count = 4 + @as(usize, input[read_pos]);
				read_pos += 1;
			}

			// A run is at most 259 bytes, far below the scratch size.
			if (fill + count > scratch.len) {
				crc.updateSlice(scratch[0..fill]);
				writer.writeAll(scratch[0..fill]) catch return Error.WriteFailed;
				emitted += fill;
				fill = 0;
			}
			fastmem.set(u8, scratch[fill..][0..count], byte);
			fill += count;
		}

		crc.updateSlice(scratch[0..fill]);
		writer.writeAll(scratch[0..fill]) catch return Error.WriteFailed;
		return emitted + fill;
	}

	fn buildInverseBwt(self: *Decompressor) Error!void {
		// Merged TT table: pack both the next position and the character byte
		// into a single u32 entry: tt[i] = (byte << 24) | next_position
		// This halves cache misses during inverse BWT (one read instead of two).
		// Position fits in 24 bits (max block size = 900,000 < 16,777,216).

		// First pass: count occurrences of each byte
		var counts: [256]u32 = fills(u32, 0, 256);
		for (self.block[0..self.block_size]) |byte| {
			counts[byte] += 1;
		}

		// Compute cumulative counts (where each character starts in sorted order)
		var cumulative: [256]u32 = undefined;
		var sum: u32 = 0;
		for (0..256) |i| {
			cumulative[i] = sum;
			sum += counts[i];
		}

		// Second pass: build merged TT table
		fastmem.set(u32, &counts, 0);
		for (0..self.block_size) |i| {
			const byte = self.block[i];
			const next_pos = cumulative[byte] + counts[byte];
			self.tt[i] = (@as(u32, byte) << 24) | next_pos;
			counts[byte] += 1;
		}
	}

	fn inverseBwt(self: *Decompressor) Error!void {
		if (self.bwt_primary_index >= self.block_size) {
			return Error.InvalidBwtIndex;
		}

		// Inverse BWT using merged TT table: each entry contains both
		// the character byte (top 8 bits) and the next position (bottom 24 bits).
		// One random read per iteration instead of two.
		self.output_len = self.block_size;
		var pos: u32 = self.bwt_primary_index;

		var i: usize = self.block_size;
		while (i > 0) {
			i -= 1;
			const entry = self.tt[pos];
			self.output[i] = @truncate(entry >> 24);
			pos = entry & 0x00FFFFFF;
			// Prefetch next iteration's merged TT entry
			@prefetch(@as([*]const u8, @ptrCast(&self.tt[pos])), .{});
		}

		// Handle randomization (if used)
		if (self.block_randomized) {
			derandomize(self.output[0..self.output_len]);
		}
	}
};

/// Apply bzip2 derandomization (used for pathological inputs)
fn derandomize(data: []u8) void {
	// Format-compatibility constant for legacy randomized bzip2 blocks.
	// This must match the canonical 512-entry sequence for interop/CRC checks.
	const rand_nums = [_]u32{
		619, 720, 127, 481, 931, 816, 813, 233, 566, 247, 985, 724, 205, 454, 863, 491,
		741, 242, 949, 214, 733, 859, 335, 708, 621, 574, 73,  654, 730, 472, 419, 436,
		278, 496, 867, 210, 399, 680, 480, 51,  878, 465, 811, 169, 869, 675, 611, 697,
		867, 561, 862, 687, 507, 283, 482, 129, 807, 591, 733, 623, 150, 238, 59,  379,
		684, 877, 625, 169, 643, 105, 170, 607, 520, 932, 727, 476, 693, 425, 174, 647,
		73,  122, 335, 530, 442, 853, 695, 249, 445, 515, 909, 545, 703, 919, 874, 474,
		882, 500, 594, 612, 641, 801, 220, 162, 819, 984, 589, 513, 495, 799, 161, 604,
		958, 533, 221, 400, 386, 867, 600, 782, 382, 596, 414, 171, 516, 375, 682, 485,
		911, 276, 98,  553, 163, 354, 666, 933, 424, 341, 533, 870, 227, 730, 475, 186,
		263, 647, 537, 686, 600, 224, 469, 68,  770, 919, 190, 373, 294, 822, 808, 206,
		184, 943, 795, 384, 383, 461, 404, 758, 839, 887, 715, 67,  618, 276, 204, 918,
		873, 777, 604, 560, 951, 160, 578, 722, 79,  804, 96,  409, 713, 940, 652, 934,
		970, 447, 318, 353, 859, 672, 112, 785, 645, 863, 803, 350, 139, 93,  354, 99,
		820, 908, 609, 772, 154, 274, 580, 184, 79,  626, 630, 742, 653, 282, 762, 623,
		680, 81,  927, 626, 789, 125, 411, 521, 938, 300, 821, 78,  343, 175, 128, 250,
		170, 774, 972, 275, 999, 639, 495, 78,  352, 126, 857, 956, 358, 619, 580, 124,
		737, 594, 701, 612, 669, 112, 134, 694, 363, 992, 809, 743, 168, 974, 944, 375,
		748, 52,  600, 747, 642, 182, 862, 81,  344, 805, 988, 739, 511, 655, 814, 334,
		249, 515, 897, 955, 664, 981, 649, 113, 974, 459, 893, 228, 433, 837, 553, 268,
		926, 240, 102, 654, 459, 51,  686, 754, 806, 760, 493, 403, 415, 394, 687, 700,
		946, 670, 656, 610, 738, 392, 760, 799, 887, 653, 978, 321, 576, 617, 626, 502,
		894, 679, 243, 440, 680, 879, 194, 572, 640, 724, 926, 56,  204, 700, 707, 151,
		457, 449, 797, 195, 791, 558, 945, 679, 297, 59,  87,  824, 713, 663, 412, 693,
		342, 606, 134, 108, 571, 364, 631, 212, 174, 643, 304, 329, 343, 97,  430, 751,
		497, 314, 983, 374, 822, 928, 140, 206, 73,  263, 980, 736, 876, 478, 430, 305,
		170, 514, 364, 692, 829, 82,  855, 953, 676, 246, 369, 970, 294, 750, 807, 827,
		150, 790, 288, 923, 804, 378, 215, 828, 592, 281, 565, 555, 710, 82,  896, 831,
		547, 261, 524, 462, 293, 465, 502, 56,  661, 821, 976, 991, 658, 869, 905, 758,
		745, 193, 768, 550, 608, 933, 378, 286, 215, 979, 792, 961, 61,  688, 793, 644,
		986, 403, 106, 366, 905, 644, 372, 567, 466, 434, 645, 210, 389, 550, 919, 135,
		780, 773, 635, 389, 707, 100, 626, 958, 165, 504, 920, 176, 193, 713, 857, 265,
		203, 50,  668, 108, 645, 990, 626, 197, 510, 357, 358, 850, 858, 364, 936, 638,
	};

	var rand_idx: usize = 0;
	// The first toggle lands on index rand_nums[0] - 2 and later ones every
	// rand_nums[i] bytes, matching reference bzip2 (black-box probes: 617, 1337).
	var count: usize = 1;

	for (data) |*byte| {
		count += 1;
		if (count >= rand_nums[rand_idx]) {
			byte.* ^= 1;
			count = 0;
			rand_idx = (rand_idx + 1) % rand_nums.len;
		}
	}
}

// ============ Compression Functions ============

/// Initial RLE encoding: compress runs of 4+ identical bytes.
/// Format: XXXX + count, where count (0-255) is additional copies beyond 4.
pub fn initialRleEncode(allocator: Allocator, input: []const u8) ![]u8 {
	var output: std.ArrayListUnmanaged(u8) = .empty;
	errdefer output.deinit(allocator);

	var i: usize = 0;
	while (i < input.len) {
		const byte = input[i];
		var run_len: usize = 1;

		// Count consecutive identical bytes
		while (i + run_len < input.len and input[i + run_len] == byte and run_len < 259) {
			run_len += 1;
		}

		if (run_len >= 4) {
			// Output 4 copies + count
			try output.append(allocator, byte);
			try output.append(allocator, byte);
			try output.append(allocator, byte);
			try output.append(allocator, byte);
			try output.append(allocator, @intCast(run_len - 4));
			i += run_len;
		} else {
			// Output bytes individually
			for (0..run_len) |_| {
				try output.append(allocator, byte);
			}
			i += run_len;
		}
	}

	return output.toOwnedSlice(allocator);
}

/// Result of BWT encoding
pub const BwtResult = struct {
	data: []u8,
	primary_index: u32,
};

// ============ SA-IS (Suffix Array by Induced Sorting) ============
// Moved to sais.zig (pure algorithm). Re-exported so bwtEncode and external
// callers keep using `buildSuffixArraySAIS` unchanged.
const sais = @import("sais.zig");
pub const buildSuffixArraySAIS = sais.buildSuffixArraySAIS;

/// Burrows-Wheeler Transform (forward transform) using SA-IS algorithm.
/// Returns the last column of the sorted rotation matrix and the primary index.
/// O(n) time complexity.
///
/// Uses string doubling technique: build SA of input++input, then filter to
/// positions < n. This correctly sorts circular rotations.
pub fn bwtEncode(allocator: Allocator, input: []const u8) !BwtResult {
	const n = input.len;
	if (n == 0) {
		const data = try allocator.alloc(u8, 0);
		return .{ .data = data, .primary_index = 0 };
	}

	// Double the string: "hello" -> "hellohello"
	// This makes suffix comparison equivalent to rotation comparison
	const doubled = try allocator.alloc(u8, n * 2);
	defer allocator.free(doubled);
	fastmem.copy(u8, doubled[0..n], input);
	fastmem.copy(u8, doubled[n..], input);

	// Build suffix array on doubled string
	const sa_doubled = try buildSuffixArraySAIS(allocator, doubled);
	defer allocator.free(sa_doubled);

	// Extract positions < n (these correspond to valid rotations)
	const output = try allocator.alloc(u8, n);
	errdefer allocator.free(output);

	var primary_index: u32 = 0;
	var out_idx: usize = 0;

	for (sa_doubled) |pos| {
		if (pos < n) {
			// BWT character: last character of rotation starting at pos
			output[out_idx] = input[(pos + n - 1) % n];
			if (pos == 0) {
				primary_index = @intCast(out_idx);
			}
			out_idx += 1;
			if (out_idx >= n) break;
		}
	}

	return .{ .data = output, .primary_index = primary_index };
}

/// Move-To-Front encoding.
/// Each input byte is replaced by its position in a list that's updated after each byte.
pub fn mtfEncode(allocator: Allocator, input: []const u8, alphabet: []const u8) ![]u8 {
	var output = try allocator.alloc(u8, input.len);
	errdefer allocator.free(output);

	// Initialize MTF list with alphabet
	var mtf: [256]u8 = undefined;
	for (alphabet, 0..) |c, i| {
		mtf[i] = c;
	}
	const alpha_len = alphabet.len;

	for (input, 0..) |byte, out_idx| {
		// Find position of byte in MTF list
		var pos: usize = 0;
		while (pos < alpha_len and mtf[pos] != byte) {
			pos += 1;
		}

		if (pos >= alpha_len) {
			// Byte not in alphabet - this shouldn't happen with valid input
			allocator.free(output);
			return Error.CorruptData;
		}

		output[out_idx] = @intCast(pos);

		// Move to front
		if (pos > 0) {
			const char = mtf[pos];
			var j = pos;
			while (j > 0) : (j -= 1) {
				mtf[j] = mtf[j - 1];
			}
			mtf[0] = char;
		}
	}

	return output;
}

/// Result of encoding a zero run with RUNA/RUNB
pub const ZeroRunResult = struct {
	symbols: [32]u8, // Max symbols needed for any run length
	len: usize,
};

/// Encode a run of zeros using bijective base-2 (RUNA/RUNB).
/// RUNA (0) contributes 1*power, RUNB (1) contributes 2*power.
pub fn encodeZeroRun(run_len: u32) ZeroRunResult {
	var result = ZeroRunResult{ .symbols = undefined, .len = 0 };

	if (run_len == 0) return result;

	// Bijective base-2 encoding:
	// To encode n, we find the sequence where sum of (symbol+1)*power = n
	var remaining = run_len;
	var power: u32 = 1;

	while (remaining > 0) {
		// At each position, we can contribute 1*power (RUNA) or 2*power (RUNB)
		// Determine which symbol to use
		if (remaining >= 2 * power and (remaining - 2 * power) % (2 * power) < power) {
			// Use RUNB
			result.symbols[result.len] = 1;
			remaining -= 2 * power;
		} else {
			// Use RUNA
			result.symbols[result.len] = 0;
			remaining -= power;
		}
		result.len += 1;
		power *= 2;
	}

	return result;
}

// ============ BitWriter ============

pub fn ByteWriter(comptime WriterType: type) type {
	return struct {
		const Self = @This();

		writer: WriterType,

		pub fn init(writer: WriterType) Self {
			return .{ .writer = writer };
		}

	pub fn writeByte(self: *Self, byte: u8) !void {
		var buf = [1]u8{byte};
		try self.writer.writeAll(&buf);
	}
	};
}

/// Bit writer that writes bits MSB first (bzip2 convention)
pub fn BitWriter(comptime WriterType: type) type {
	return struct {
		const Self = @This();

		writer: WriterType,
		buffer: u64,
		bits_in_buffer: u6,

		pub fn init(writer: WriterType) Self {
			return .{
				.writer = writer,
				.buffer = 0,
				.bits_in_buffer = 0,
			};
		}

		/// Write n bits (MSB first), n can be 0-32
		pub fn writeBits(self: *Self, value: u32, n: u6) !void {
			if (n == 0) return;

			const mask: u64 = (@as(u64, 1) << n) - 1;
			self.buffer = (self.buffer << n) | (@as(u64, value) & mask);
			self.bits_in_buffer += n;

			while (self.bits_in_buffer >= 8) {
				self.bits_in_buffer -= 8;
				const byte: u8 = @truncate(self.buffer >> self.bits_in_buffer);
				try self.writer.writeByte(byte);
			}
		}

		/// Write a single bit
		pub fn writeBit(self: *Self, bit: u1) !void {
			try self.writeBits(bit, 1);
		}

		/// Flush remaining bits (padded with zeros)
		pub fn flush(self: *Self) !void {
			if (self.bits_in_buffer > 0) {
				const remaining: u6 = 8 - self.bits_in_buffer;
				const byte: u8 = @truncate(self.buffer << remaining);
				try self.writer.writeByte(byte);
				self.buffer = 0;
				self.bits_in_buffer = 0;
			}
		}
	};
}

// ============ Huffman Encoding ============

/// Build Huffman code lengths from symbol frequencies.
/// Returns array of code lengths (0 = symbol not used).
pub fn buildHuffmanLengths(freqs: []const u32, num_symbols: usize) [MAX_ALPHA_SIZE]u8 {
	var lengths: [MAX_ALPHA_SIZE]u8 = fills(u8, 0, MAX_ALPHA_SIZE);

	if (num_symbols == 0) return lengths;

	// Simple approach: assign lengths based on frequency ranking
	// More frequent symbols get shorter codes
	// This is a simplified version - real bzip2 uses package-merge algorithm

	// Find total frequency
	var total_freq: u64 = 0;
	for (freqs[0..num_symbols]) |f| {
		total_freq += f;
	}

	if (total_freq == 0) {
		// All symbols have zero frequency - assign length 1 to first symbol
		lengths[0] = 1;
		return lengths;
	}

	// Assign lengths based on frequency (simplified)
	// Use a basic strategy: frequent symbols get shorter codes
	for (0..num_symbols) |i| {
		if (freqs[i] > 0) {
			// Calculate ideal length based on Shannon entropy
			// length ≈ -log2(probability)
			const prob = @as(f64, @floatFromInt(freqs[i])) / @as(f64, @floatFromInt(total_freq));
			const ideal_len = -@log2(prob);
			var len: u8 = @intFromFloat(@max(1.0, @min(20.0, @ceil(ideal_len))));
			// Ensure minimum length of 1
			if (len == 0) len = 1;
			lengths[i] = len;
		}
	}

	// Ensure at least one symbol has length 1 for valid Huffman tree
	var has_short: bool = false;
	for (lengths[0..num_symbols]) |l| {
		if (l > 0 and l <= 2) {
			has_short = true;
			break;
		}
	}
	if (!has_short) {
		// Find the most frequent symbol and give it a shorter code
		var max_freq: u32 = 0;
		var max_idx: usize = 0;
		for (0..num_symbols) |i| {
			if (freqs[i] > max_freq) {
				max_freq = freqs[i];
				max_idx = i;
			}
		}
		if (max_freq > 0) {
			lengths[max_idx] = 1;
		}
	}

	return lengths;
}

/// Compute optimal Huffman code lengths from symbol frequencies.
/// Uses a simplified heap-based algorithm, then limits lengths to max_len.
/// Returns code lengths for each symbol (0 for unused symbols).
fn computeHuffmanLengths(freqs: []const u32, num_symbols: usize, max_len: u8) [MAX_ALPHA_SIZE]u8 {
	var lengths: [MAX_ALPHA_SIZE]u8 = fills(u8, 0, MAX_ALPHA_SIZE);

	if (num_symbols == 0) return lengths;
	if (num_symbols == 1) {
		lengths[0] = 1;
		return lengths;
	}

	// Count non-zero frequencies
	var num_used: usize = 0;
	for (freqs[0..num_symbols]) |f| {
		if (f > 0) num_used += 1;
	}

	if (num_used == 0) return lengths;
	if (num_used == 1) {
		// Single symbol - give it length 1
		for (freqs[0..num_symbols], 0..) |f, i| {
			if (f > 0) {
				lengths[i] = 1;
				break;
			}
		}
		return lengths;
	}

	// Node structure for Huffman tree building
	// We use indices: 0..num_symbols are leaves, num_symbols.. are internal nodes
	const Node = struct {
		freq: u64,
		left: u16, // Child index or 0xFFFF for leaf
		right: u16,
		depth: u8,
	};

	var nodes: [MAX_ALPHA_SIZE * 2]Node = undefined;
	var num_nodes: usize = 0;

	// Initialize leaf nodes for used symbols
	var symbol_to_node: [MAX_ALPHA_SIZE]u16 = fills(u16, 0xFFFF, MAX_ALPHA_SIZE);
	for (freqs[0..num_symbols], 0..) |f, i| {
		if (f > 0) {
			symbol_to_node[i] = @intCast(num_nodes);
			nodes[num_nodes] = .{
				.freq = f,
				.left = 0xFFFF,
				.right = 0xFFFF,
				.depth = 0,
			};
			num_nodes += 1;
		}
	}

	// Build Huffman tree using min-heap for O(n log n) complexity
	// Heap stores node indices, ordered by frequency
	var heap: [MAX_ALPHA_SIZE * 2]u16 = undefined;
	var heap_size: usize = 0;

	// Heap helper functions (inline for performance)
	const heapLess = struct {
		fn call(n: []const Node, a: u16, b: u16) bool {
			return n[a].freq < n[b].freq;
		}
	}.call;

	const heapSwap = struct {
		fn call(h: []u16, i: usize, j: usize) void {
			const tmp = h[i];
			h[i] = h[j];
			h[j] = tmp;
		}
	}.call;

	const heapBubbleUp = struct {
		fn call(n: []const Node, h: []u16, idx: usize) void {
			var i = idx;
			while (i > 0) {
				const parent = (i - 1) / 2;
				if (!heapLess(n, h[i], h[parent])) break;
				heapSwap(h, i, parent);
				i = parent;
			}
		}
	}.call;

	const heapBubbleDown = struct {
		fn call(n: []const Node, h: []u16, size: usize, idx: usize) void {
			var i = idx;
			while (true) {
				var smallest = i;
				const left = 2 * i + 1;
				const right = 2 * i + 2;
				if (left < size and heapLess(n, h[left], h[smallest])) {
					smallest = left;
				}
				if (right < size and heapLess(n, h[right], h[smallest])) {
					smallest = right;
				}
				if (smallest == i) break;
				heapSwap(h, i, smallest);
				i = smallest;
			}
		}
	}.call;

	// Insert initial nodes into heap - O(n log n)
	for (0..num_nodes) |i| {
		heap[heap_size] = @intCast(i);
		heapBubbleUp(&nodes, &heap, heap_size);
		heap_size += 1;
	}

	// Build Huffman tree by repeatedly combining two smallest nodes - O(n log n)
	while (heap_size > 1) {
		// Extract two smallest
		const min1_idx = heap[0];
		heap[0] = heap[heap_size - 1];
		heap_size -= 1;
		heapBubbleDown(&nodes, &heap, heap_size, 0);

		const min2_idx = heap[0];
		heap[0] = heap[heap_size - 1];
		heap_size -= 1;
		heapBubbleDown(&nodes, &heap, heap_size, 0);

		// Combine into new internal node
		nodes[num_nodes] = .{
			.freq = nodes[min1_idx].freq + nodes[min2_idx].freq,
			.left = min1_idx,
			.right = min2_idx,
			.depth = 0,
		};

		// Insert new node into heap
		heap[heap_size] = @intCast(num_nodes);
		heapBubbleUp(&nodes, &heap, heap_size);
		heap_size += 1;
		num_nodes += 1;
	}

	// Calculate depths (code lengths) by traversing from root
	const root = num_nodes - 1;
	nodes[root].depth = 0;

	// Process nodes in reverse order (root to leaves)
	var i: usize = num_nodes;
	while (i > 0) {
		i -= 1;
		const node = nodes[i];
		if (node.left != 0xFFFF) {
			nodes[node.left].depth = node.depth + 1;
			nodes[node.right].depth = node.depth + 1;
		}
	}

	// Extract lengths for original symbols
	// IMPORTANT: All symbols must have a valid non-zero length for canonical Huffman encoding
	// Symbols with 0 frequency get max_len (least efficient, but correct for encoder/decoder agreement)
	for (0..num_symbols) |sym| {
		const node_idx = symbol_to_node[sym];
		if (node_idx != 0xFFFF) {
			var len = nodes[node_idx].depth;
			// Clamp to max_len
			if (len > max_len) len = max_len;
			if (len < 1) len = 1;
			lengths[sym] = len;
		} else {
			// Symbol had 0 frequency - assign max_len for valid Huffman encoding
			lengths[sym] = max_len;
		}
	}

	// If any lengths were clamped, we need to rebalance to maintain valid Huffman
	// For simplicity, use package-merge style adjustment: if over limit, steal from longest
	var iterations: u32 = 0;
	while (iterations < 100) { // Safety limit
		iterations += 1;
		// Check Kraft inequality: sum of 2^(-len) must equal 1
		var kraft: u64 = 0;
		const base: u64 = @as(u64, 1) << @as(u6, @intCast(max_len));
		for (lengths[0..num_symbols]) |len| {
			kraft += base >> @as(u6, @intCast(len));
		}

		if (kraft == base) break; // Valid

		if (kraft > base) {
			// Over-subscribed: need to make some codes longer
			// Find shortest code and make it longer
			var shortest: u8 = max_len;
			var shortest_idx: usize = 0;
			for (lengths[0..num_symbols], 0..) |len, idx| {
				if (len < shortest) {
					shortest = len;
					shortest_idx = idx;
				}
			}
			if (lengths[shortest_idx] < max_len) {
				lengths[shortest_idx] += 1;
			}
		} else {
			// Under-subscribed: need to make some codes shorter
			// Find longest code and make it shorter
			var longest: u8 = 1;
			var longest_idx: usize = 0;
			for (lengths[0..num_symbols], 0..) |len, idx| {
				if (len > longest) {
					longest = len;
					longest_idx = idx;
				}
			}
			if (lengths[longest_idx] > 1) {
				lengths[longest_idx] -= 1;
			} else {
				break; // Can't improve further
			}
		}
	}

	return lengths;
}

/// Build canonical Huffman codes from lengths.
/// Returns array of codes corresponding to each symbol.
pub fn buildHuffmanCodes(lengths: []const u8, num_symbols: usize) [MAX_ALPHA_SIZE]u32 {
	var codes: [MAX_ALPHA_SIZE]u32 = fills(u32, 0, MAX_ALPHA_SIZE);

	// Count codes of each length
	var count: [MAX_CODE_LEN + 1]u32 = fills(u32, 0, (MAX_CODE_LEN + 1));
	for (lengths[0..num_symbols]) |len| {
		if (len > 0 and len <= MAX_CODE_LEN) {
			count[len] += 1;
		}
	}

	// Compute first code of each length
	var first_code: [MAX_CODE_LEN + 2]u32 = fills(u32, 0, (MAX_CODE_LEN + 2));
	var code: u32 = 0;
	for (1..MAX_CODE_LEN + 1) |len| {
		first_code[len] = code;
		code = (code + count[len]) << 1;
	}

	// Assign codes to symbols
	var next_code: [MAX_CODE_LEN + 1]u32 = undefined;
	for (0..MAX_CODE_LEN + 1) |i| {
		next_code[i] = first_code[i];
	}

	for (0..num_symbols) |i| {
		const len = lengths[i];
		if (len > 0 and len <= MAX_CODE_LEN) {
			codes[i] = next_code[len];
			next_code[len] += 1;
		}
	}

	return codes;
}

const BlockPrepared = struct {
	crc: u32,
	primary_index: u32,
	in_use: [256]bool,
	num_in_use: usize,
	alpha_size: usize,
	lengths: [MAX_ALPHA_SIZE]u8,
	codes: [MAX_ALPHA_SIZE]u32,
	symbols: []u16,
	original_len: usize = 0,
	/// Unused selectors written after the required ones. The format allows up
	/// to 32767; real encoders write exactly ceil(symbols / 50), so this stays
	/// 0 except in tests that build legal over-long selector lists.
	extra_selectors: usize = 0,
	/// Legacy randomized-block flag. Encoders leave it 0; tests set it to
	/// build randomized blocks for the decoder.
	randomized: bool = false,

	pub fn deinit(self: *BlockPrepared, allocator: Allocator) void {
		allocator.free(self.symbols);
		self.* = undefined;
	}
};

fn updateStreamCrc(stream_crc: u32, block_crc: u32) u32 {
	return ((stream_crc << 1) | (stream_crc >> 31)) ^ block_crc;
}

fn prepareBlock(allocator: Allocator, input: []const u8) !BlockPrepared {
	var block_crc = Crc32Bzip2.init();
	block_crc.updateSlice(input);
	const crc_value = block_crc.final();

	const rle_data = try initialRleEncode(allocator, input);
	defer allocator.free(rle_data);

	const bwt_result = try bwtEncode(allocator, rle_data);
	defer allocator.free(bwt_result.data);

	var in_use = fills(bool, false, 256);
	for (bwt_result.data) |b| {
		in_use[b] = true;
	}

	var seq_to_unseq: [256]u8 = undefined;
	var unseq_to_seq: [256]u8 = undefined;
	var num_in_use: usize = 0;
	for (0..256) |i| {
		if (in_use[i]) {
			seq_to_unseq[num_in_use] = @intCast(i);
			unseq_to_seq[i] = @intCast(num_in_use);
			num_in_use += 1;
		}
	}

	var mtf_data = try allocator.alloc(u8, bwt_result.data.len);
	defer allocator.free(mtf_data);

	var mtf_list: [256]u8 = undefined;
	var mtf_reverse: [256]u8 = undefined; // Reverse lookup: mtf_reverse[sym] = position of sym in mtf_list
	for (0..num_in_use) |i| {
		mtf_list[i] = @intCast(i);
		mtf_reverse[i] = @intCast(i); // Identity mapping initially
	}

	for (bwt_result.data, 0..) |byte, i| {
		const seq = unseq_to_seq[byte];
		const pos: usize = mtf_reverse[seq]; // O(1) lookup instead of linear scan
		mtf_data[i] = @intCast(pos);
		if (pos > 0) {
			const val = mtf_list[pos];
			// Update reverse lookup for shifted elements
			var j = pos;
			while (j > 0) : (j -= 1) {
				mtf_list[j] = mtf_list[j - 1];
				mtf_reverse[mtf_list[j]] = @intCast(j);
			}
			mtf_list[0] = val;
			mtf_reverse[val] = 0;
		}
	}

	var symbols: std.ArrayListUnmanaged(u16) = .empty;
	errdefer symbols.deinit(allocator);

	var idx: usize = 0;
	while (idx < mtf_data.len) {
		if (mtf_data[idx] == 0) {
			var run_len: u32 = 0;
			while (idx < mtf_data.len and mtf_data[idx] == 0) {
				run_len += 1;
				idx += 1;
			}
			const encoded = encodeZeroRun(run_len);
			for (encoded.symbols[0..encoded.len]) |s| {
				try symbols.append(allocator, s);
			}
		} else {
			try symbols.append(allocator, @as(u16, mtf_data[idx]) + 1);
			idx += 1;
		}
	}

	const eob: u16 = @intCast(num_in_use + 1);
	try symbols.append(allocator, eob);

	const alpha_size = num_in_use + 2;
	var freqs: [MAX_ALPHA_SIZE]u32 = fills(u32, 0, MAX_ALPHA_SIZE);
	for (symbols.items) |s| {
		freqs[s] += 1;
	}

	const lengths = computeHuffmanLengths(&freqs, alpha_size, 17);
	const codes = buildHuffmanCodes(&lengths, alpha_size);

	const symbols_slice = try symbols.toOwnedSlice(allocator);

	return .{
		.crc = crc_value,
		.primary_index = bwt_result.primary_index,
		.in_use = in_use,
		.num_in_use = num_in_use,
		.alpha_size = alpha_size,
		.lengths = lengths,
		.codes = codes,
		.symbols = symbols_slice,
		.original_len = input.len,
	};
}

fn writeBlock(bits: *BitWriter(ByteWriter(*std.Io.Writer)), block: *const BlockPrepared) !void {
	try bits.writeBits(@truncate(BLOCK_MAGIC >> 24), 24);
	try bits.writeBits(@truncate(BLOCK_MAGIC & 0xFFFFFF), 24);
	try bits.writeBits(block.crc, 32);
	try bits.writeBit(@intFromBool(block.randomized));
	try bits.writeBits(block.primary_index, 24);

	var group_bitmap: u16 = 0;
	for (0..16) |g| {
		for (0..16) |s| {
			const byte = g * 16 + s;
			if (block.in_use[byte]) {
				group_bitmap |= @as(u16, 0x8000) >> @intCast(g);
				break;
			}
		}
	}
	try bits.writeBits(group_bitmap, 16);

	for (0..16) |g| {
		if (group_bitmap & (@as(u16, 0x8000) >> @intCast(g)) != 0) {
			var sym_bitmap: u16 = 0;
			for (0..16) |s| {
				const byte = g * 16 + s;
				if (block.in_use[byte]) {
					sym_bitmap |= @as(u16, 0x8000) >> @intCast(s);
				}
			}
			try bits.writeBits(sym_bitmap, 16);
		}
	}

	try bits.writeBits(2, 3);
	const num_selectors = (block.symbols.len + GROUP_SIZE - 1) / GROUP_SIZE + block.extra_selectors;
	try bits.writeBits(@intCast(num_selectors), 15);

	for (0..num_selectors) |_| {
		try bits.writeBit(0);
	}

	var curr_len: i32 = @intCast(block.lengths[0]);
	try bits.writeBits(@intCast(curr_len), 5);
	for (0..block.alpha_size) |i| {
		const target_len: i32 = @intCast(block.lengths[i]);
		while (curr_len != target_len) {
			try bits.writeBit(1);
			if (curr_len < target_len) {
				try bits.writeBit(0);
				curr_len += 1;
			} else {
				try bits.writeBit(1);
				curr_len -= 1;
			}
		}
		try bits.writeBit(0);
	}

	curr_len = @intCast(block.lengths[0]);
	try bits.writeBits(@intCast(curr_len), 5);
	for (0..block.alpha_size) |i| {
		const target_len: i32 = @intCast(block.lengths[i]);
		while (curr_len != target_len) {
			try bits.writeBit(1);
			if (curr_len < target_len) {
				try bits.writeBit(0);
				curr_len += 1;
			} else {
				try bits.writeBit(1);
				curr_len -= 1;
			}
		}
		try bits.writeBit(0);
	}

	for (block.symbols) |sym| {
		const code = block.codes[sym];
		const len = block.lengths[sym];
		try bits.writeBits(code, @intCast(len));
	}
}

fn writeSingleBlockStream(writer: *std.Io.Writer, level: u8, block: *const BlockPrepared) !void {
	try writer.writeAll(&STREAM_MAGIC);

	var byte_writer = ByteWriter(@TypeOf(writer)).init(writer);
	try byte_writer.writeByte('0' + level);

	var bits = BitWriter(@TypeOf(byte_writer)).init(byte_writer);
	try writeBlock(&bits, block);

	try bits.writeBits(@truncate(FOOTER_MAGIC >> 24), 24);
	try bits.writeBits(@truncate(FOOTER_MAGIC & 0xFFFFFF), 24);
	try bits.writeBits(block.crc, 32);
	try bits.flush();
}

fn RleBlockReader(comptime ReaderType: type) type {
	return struct {
		const Self = @This();

		reader: ReaderType,
		carry: std.ArrayListUnmanaged(u8) = .empty,
		carry_pos: usize = 0,
		eof: bool = false,

		fn init(reader: ReaderType) Self {
			return .{ .reader = reader };
		}

		fn deinit(self: *Self, allocator: Allocator) void {
			self.carry.deinit(allocator);
		}

		fn fillCarry(self: *Self, allocator: Allocator) !bool {
			if (self.carry_pos < self.carry.items.len) return true;
			if (self.eof) return false;

			self.carry.clearRetainingCapacity();
			self.carry_pos = 0;

			const reader_any = if (@typeInfo(ReaderType) == .pointer) self.reader else &self.reader;
			var buf: [8192]u8 = undefined;
			const n = try readAny(reader_any, &buf);
			if (n == 0) {
				self.eof = true;
				return false;
			}
			try self.carry.appendSlice(allocator, buf[0..n]);
			return true;
		}

		fn nextBlock(self: *Self, allocator: Allocator, max_rle_size: usize) !?[]u8 {
			var block: std.ArrayListUnmanaged(u8) = .empty;
			errdefer block.deinit(allocator);

			var encoded_complete: usize = 0;
			var run_len: usize = 0;
			var run_byte: u8 = 0;

			while (true) {
				if (!try self.fillCarry(allocator)) break;

				const byte = self.carry.items[self.carry_pos];
				var prospective_complete = encoded_complete;
				var prospective_run_len = run_len;
				var prospective_run_byte = run_byte;

				if (run_len == 0) {
					prospective_run_len = 1;
					prospective_run_byte = byte;
				} else if (byte == run_byte and run_len < 259) {
					prospective_run_len = run_len + 1;
				} else {
					prospective_complete = encoded_complete + encodedLenForRun(run_len);
					prospective_run_len = 1;
					prospective_run_byte = byte;
				}

				const prospective_total = prospective_complete + encodedLenForRun(prospective_run_len);
				if (block.items.len > 0 and prospective_total > max_rle_size) {
					break;
				}

				self.carry_pos += 1;
				try block.append(allocator, byte);

				encoded_complete = prospective_complete;
				run_len = prospective_run_len;
				run_byte = prospective_run_byte;

				if (self.carry_pos >= self.carry.items.len) {
					self.carry.clearRetainingCapacity();
					self.carry_pos = 0;
				}
			}

			if (block.items.len == 0) {
				if (self.eof) return null;
				return null;
			}

			const slice = try block.toOwnedSlice(allocator);
			return @as(?[]u8, slice);
		}
	};
}

// ============ High-Level API ============

/// Compress data using bzip2 algorithm.
/// Caller owns the returned slice and must free it with the provided allocator.
pub fn compress(allocator: Allocator, input: []const u8) Error![]u8 {
	return compressWithOptions(allocator, input, .{});
}

pub fn compressWithOptions(allocator: Allocator, input: []const u8, options: CompressOptions) Error![]u8 {
	var output: std.ArrayListUnmanaged(u8) = .empty;
	errdefer output.deinit(allocator);
	var aw: std.Io.Writer.Allocating = .fromArrayList(allocator, &output);
	errdefer aw.deinit();
	var reader: std.Io.Reader = .fixed(input);
	try compressStreamWithOptions(allocator, &reader, &aw.writer, options);
	output = aw.toArrayList();
	return output.toOwnedSlice(allocator);
}

pub fn compressStream(allocator: Allocator, reader: *std.Io.Reader, writer: *std.Io.Writer) Error!void {
	return compressStreamWithOptions(allocator, reader, writer, .{});
}

pub fn compressStreamWithOptions(allocator: Allocator, reader: *std.Io.Reader, writer: *std.Io.Writer, options: CompressOptions) Error!void {
	const block_size = try options.blockSizeBytes();
	var block_reader = RleBlockReader(*std.Io.Reader).init(reader);
	defer block_reader.deinit(allocator);

	if (options.concatenated) {
		while (true) {
			const data_opt = try block_reader.nextBlock(allocator, block_size);
			if (data_opt == null) break;
			const data = data_opt.?;
			defer allocator.free(data);
			var block = try prepareBlock(allocator, data);
			defer block.deinit(allocator);
			try writeSingleBlockStream(writer, options.level, &block);
		}
		return;
	}

	try writer.writeAll(&STREAM_MAGIC);
	var byte_writer = ByteWriter(*std.Io.Writer).init(writer);
	try byte_writer.writeByte(@as(u8, '0') + @as(u8, options.level));
	var bits = BitWriter(@TypeOf(byte_writer)).init(byte_writer);
	var stream_crc: u32 = 0;

	while (true) {
		const data_opt = try block_reader.nextBlock(allocator, block_size);
		if (data_opt == null) break;
		const data = data_opt.?;
		defer allocator.free(data);
		var block = try prepareBlock(allocator, data);
		defer block.deinit(allocator);
		try writeBlock(&bits, &block);
		stream_crc = updateStreamCrc(stream_crc, block.crc);
	}

	try bits.writeBits(@truncate(FOOTER_MAGIC >> 24), 24);
	try bits.writeBits(@truncate(FOOTER_MAGIC & 0xFFFFFF), 24);
	try bits.writeBits(stream_crc, 32);
	try bits.flush();
}

/// Decompress bzip2 data from a slice, checking every block and stream CRC.
/// Concatenated streams are decoded in order into one buffer.
pub fn decompress(allocator: Allocator, input: []const u8) Error![]u8 {
	return decompressWithOptions(allocator, input, .{});
}

pub fn decompressWithOptions(allocator: Allocator, input: []const u8, options: DecompressOptions) Error![]u8 {
	_ = options;
	var output: std.ArrayListUnmanaged(u8) = .empty;
	errdefer output.deinit(allocator);
	var aw: std.Io.Writer.Allocating = .fromArrayList(allocator, &output);
	errdefer aw.deinit();
	var reader: std.Io.Reader = .fixed(input);
	try decompressStream(allocator, &reader, &aw.writer, .{});
	output = aw.toArrayList();
	return output.toOwnedSlice(allocator);
}

pub const Diagnostics = struct {
	pub const Phase = enum {
		stream_header,
		block_header,
		symbol_map,
		selectors,
		huffman_tables,
		symbol_data,
		block_reconstruct,
		block_crc,
		stream_footer,
	};

	phase: Phase = .stream_header,
	/// Input bits consumed when the error was detected.
	bit_offset: u64 = 0,
	/// Zero-based index of the concatenated stream being decoded.
	stream_index: u32 = 0,
	stream_start_bit: u64 = 0,
	/// Zero-based block index within the current stream. In the
	/// stream_footer phase this equals the number of blocks in the stream.
	block_index: u32 = 0,
	/// Bit offset of the current block's 48-bit magic; null outside a block.
	block_start_bit: ?u64 = null,
	/// The corruption behind the error lies in [window_start_bit, bit_offset).
	/// This is the start of the most recent CRC-verified block in the current
	/// stream (else the stream start). It is not that block's end: a CRC covers
	/// decoded bytes, not bit layout, so a flip can leave a block's output intact
	/// yet change its length and break the framing of what follows. Unlike
	/// block_start_bit, the window holds when framing is desynchronized.
	window_start_bit: u64 = 0,
	/// Set for BlockCrcMismatch / StreamCrcMismatch.
	stored_crc: ?u32 = null,
	computed_crc: ?u32 = null,
	/// Streams and blocks fully decoded and verified (also set on success).
	streams: u32 = 0,
	blocks: u32 = 0,
	/// Set for TrailingData: the bytes after the last complete stream.
	trailing: ?Trailing = null,

	pub const Trailing = struct {
		/// Byte offset where the trailing data starts (the end of the last
		/// complete stream, after its padding bits).
		offset: u64,
		/// Trailing bytes up to the end of the input.
		length: u64,
		/// Every trailing byte is zero (padding a producer may have written).
		all_zero: bool,
		/// The bytes begin as a stream header would ("B", "BZ", "BZh" or
		/// "BZh" with a bad level digit): a truncated or damaged next
		/// stream, not foreign data.
		starts_with_partial_header: bool,
	};

	pub fn byteOffset(self: Diagnostics) u64 {
		return self.bit_offset / 8;
	}

	/// Bit within `byteOffset()`, counted from the most significant bit
	/// (bzip2 packs bits MSB-first), so 0 is the 0x80 bit.
	pub fn bitInByte(self: Diagnostics) u3 {
		return @intCast(self.bit_offset % 8);
	}
};

pub const StreamOptions = struct {
	diagnostics: ?*Diagnostics = null,
};

/// Streaming decode/verify: pulls compressed bytes from any reader (a
/// `*std.Io.Reader` or anything with `read`), writes decoded bytes to any
/// writer with `writeAll` (use `std.Io.Writer.Discarding` to verify only).
/// Checks every block CRC and each stream CRC across concatenated streams;
/// memory is the decoder's per-block working state, independent of stream length.
pub fn decompressStream(allocator: Allocator, reader: *std.Io.Reader, writer: *std.Io.Writer, options: StreamOptions) Error!void {
	var decompressor = try Decompressor.init(allocator);
	defer decompressor.deinit();
	defer if (options.diagnostics) |d| {
		d.* = decompressor.diag;
	};
	try decompressor.decompress(reader, writer);
}

