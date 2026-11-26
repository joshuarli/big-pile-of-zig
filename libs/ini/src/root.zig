const parser = @import("ini.zig");

pub const Record = parser.Record;
pub const KeyValue = parser.KeyValue;
pub const Parser = parser.Parser;
pub const Options = parser.Options;
pub const default_max_line_bytes = parser.default_max_line_bytes;
pub const parse = parser.parse;
pub const parseWithOptions = parser.parseWithOptions;
pub const readLine = parser.readLine;

pub const xsh = @import("xsh.zig");
