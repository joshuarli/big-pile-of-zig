# tui

Terminal input parsing and cell rendering, from
[`rockorager/libvaxis`](https://github.com/rockorager/libvaxis) at `cdd165a`.
It uses no terminfo: support for each feature is found by querying the terminal.

The library does no terminal I/O of its own. Input is the bytes you give
`Parser`, and output goes to a `std.Io.Writer` you own. You open the terminal,
set raw mode, read, and handle SIGWINCH. `libs/process` has terminal handoff,
and `zio` is the runtime.

## Use

`conformance/harness.zig` is a complete small caller, with its terminal in
`conformance/Terminal.zig`. The parts are:

```zig
const tui = @import("tui");

var vx = try tui.init(io, gpa, environ_map, .{});
defer vx.deinit(gpa, writer);
var parser: tui.Parser = .{ .cursor_position_requests = &vx.cursor_position_requests };
var cache: tui.GraphemeCache = .{};

// `input` holds unread bytes. An `n` of 0 means the sequence is incomplete:
// keep the bytes and read more.
const result = try parser.parse(input, vx.pasteAllocator());
if (result.event) |event|
    try tui.dispatch(&sink, &vx, &cache, Event, event, vx.pasteAllocator());

// Once at the start, and again whenever the terminal's size changes.
try vx.resize(gpa, writer, winsize);

const window = vx.window();
window.clear();
_ = window.printSegment(.{ .text = "hello" }, .{});
try vx.render(writer);
try writer.flush();
```

- **Events.** `Event` is your tagged union. A field named like one in
  `src/event.zig` receives that event, through `sink.postEvent`. `dispatch`
  records capability replies on `vx` itself.
- **A lone ESC.** `parse` reads a buffer that holds only `0x1b` as the Escape
  key. If more bytes may be on the way, check for them before you call it.
- **Malformed input.** A parse error gives no length. Drop the buffer.
- **Capabilities.** On one task, call `queryTerminalSend`, dispatch until
  `cap_da1` or your own timeout, then `finishQueries` and
  `enableDetectedFeatures`. If another task reads the input, `queryTerminal`
  does this and waits.
- **Crashes.** Nothing here restores the terminal on a panic. Write
  `ctlseqs.csi_u_pop`, `mouse_reset`, `bp_reset` and `rmcup`, then restore the
  termios state.

## Width and graphemes

`gwidth` measures a string in cells, and `unicode.graphemeIterator` finds its
clusters. Both use the Unicode 18.0.0 tables in `libs/text`.

- Clusters follow UAX #29 with one tailoring from UTS #51, which upstream
  also has: an emoji modifier joins only the modifier base right before it.
  `libs/text` follows UAX #29 exactly and joins it to anything.
- Ambiguous-width characters are one cell.
- An ill-formed sequence becomes one U+FFFD and takes the byte that broke it.
  `text.xsh.utf8Text` replaces maximal subparts instead.

## Changes from upstream

- `loop.zig`, `queue.zig` and `tty.zig` are not here. They are an event loop, a
  blocking queue, and a tty with a process-wide SIGWINCH task. The part of
  `loop.zig` that applies events to a `Vaxis` is `src/dispatch.zig`.
- `vxfw`, the widgets, the C API, Windows consoles, benchmarks and examples are
  not here either.
- `uucode` is replaced by `libs/text`.

## Verification

`./zig build test-unit -Dmodule=tui` runs the unit tests and compiles the
conformance suites. The suites check the renderer against a real terminal, so
run them in one:

```sh
./zig build --build-file libs/tui/build.zig conformance -Dsuite=text_sizing -- --no-visual
./zig build --build-file libs/tui/build.zig conformance -Dsuite=kitty_graphics -- --no-visual
```

Without `--no-visual` they also ask you to confirm what you see.

## License

MIT. See [`LICENSE`](LICENSE).
