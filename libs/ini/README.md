# INI parser library

This is a very simple ini-parser library that provides:
- Raw record reading
- Leading/trailing whitespace removal
- Comments
- Zig API
- C API

## Usage example

### Zig 

```zig
pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const file = try std.Io.Dir.cwd().openFile(io, "example.ini", .{});
    defer file.close(io);

    var read_buffer: [1024]u8 = undefined;
    var file_reader = file.reader(io, &read_buffer);
    var parser = ini.parse(init.gpa, &file_reader.interface, ";#");
    defer parser.deinit();

    var write_buffer: [1024]u8 = undefined;
    var file_writer = std.Io.File.stdout().writer(io, &write_buffer);
    const writer = &file_writer.interface;
    defer writer.flush() catch @panic("Could not flush to stdout");

    while (try parser.next()) |record| {
        switch (record) {
            .section => |heading| try writer.print("[{s}]\n", .{heading}),
            .property => |kv| try writer.print("{s} = {s}\n", .{ kv.key, kv.value }),
            .enumeration => |value| try writer.print("{s}\n", .{value}),
        }
    }
}```

### C

```c
#include <ini.h>

#include <stdio.h>
#include <stdbool.h>

int main() {
  FILE * f = fopen("example.ini", "r");
  if(!f)
    return 1;

  struct ini_Parser parser;
  char read_buffer[1024] = {0};
  ini_create_file(&parser, read_buffer, sizeof read_buffer, f, ";#", 2);

  struct ini_Record record;
  while(true)
  {
    enum ini_Error error = ini_next(&parser, &record);
    if(error != INI_SUCCESS)
      goto cleanup;

    switch(record.type) {
      case INI_RECORD_NUL: goto done;
      case INI_RECORD_SECTION:
        printf("[%s]\n", record.section);
        break;
      case INI_RECORD_PROPERTY:
        printf("%s = %s\n", record.property.key, record.property.value);
        break;
      case INI_RECORD_ENUMERATION:
        printf("%s\n", record.enumeration);
        break;
    }

  }
done:

cleanup:
  ini_destroy(&parser);
  fclose(f);
  return 0;
}
```

## Maintained contract (BPOZ-39)

`ini.parse` keeps the donor signature and its default 4096-byte line limit.
`ini.parseWithOptions(allocator, reader, comment_characters, .{ .max_line_bytes = n })`
sets the limit; a line longer than `n` bytes, excluding its line break, fails
with `error.LineTooLong` instead of the donor's fixed `error.StreamTooLong`.
`ini.readLine` exposes the same bounded framing to callers. The donor's C API
is not imported.

`ini.xsh` adds XSH's value policy. `decode` returns a document whose values are
always text: `=` and `:` delimit keys, names keep their case, duplicate names
and name/section collisions fail with `error.DuplicateKey`, a key without a
value or an unterminated section fails with `error.Syntax`, quoted values and
indented continuation lines follow XSH's rules, and inline comments start only
after whitespace. `encode` writes sorted globals followed by sorted sections,
quotes values that need it, writes line breaks as indented continuations, and
rejects non-string values, nested sections, invalid names and trailing line
breaks with `error.UnsupportedValue`. `readFile` and `writeFile` apply the same
policy at a directory; writing without `overwrite` fails with `error.Exists`
before any bytes are written.

Names and text are borrowed from the caller's allocator. `Document.deinit`
frees the indexes, so an arena is the intended owner for decoded documents.

Known differences from XSH 88c37ad:

- XSH has no per-line limit; ours is caller-configurable and defaults to 4096
  inclusive bytes. The donor's `streamDelimiterLimit(.limited(4096))` accepted
  4095 bytes before a newline.
- Our reader splits lines on `\n` and strips a trailing `\r`. XSH's deserializer
  also treats a bare `\r` as a line break.
- XSH reports a refused overwrite as `ini-write`; this library returns
  `error.Exists`. XSH's codec input cap is 64 MiB; `DecodeOptions.max_document_bytes`
  makes it configurable.
