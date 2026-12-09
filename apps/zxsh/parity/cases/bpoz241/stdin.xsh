# Origin: decode_stdin in tests/xsh/stdlib/compression.xsh at the target:
# standard input is sniffed once and replayed, unrecognized input passes
# through only when asked, and a truncated stream leaves partial output.
const CHILD = r"""
let passing = args.len() > 1
compression.transform(null, null, args[0], decode: true, pass_through: passing)?
"""

proc run_child(format: Str, input: Bytes, force: Bool) [fs, process, error] -> Result[Str] {
  let exe = applet.current_exe()?
  let argv = [exe.display(), "child.xsh", "--", format].extend(if force { ["force"] } else { [] })
  let status = process.run(process.command_argv(exe, argv, fp".", {}, input, fp"out", fp"err", timeout: 10s))?
  let out = fp"out".read_bytes()?
  let shown = if out == input { "input" } else if out == b"" { "empty" } else { f"{out.len()} bytes" }
  Ok(f"status={status.exit_code()?} stdout={shown}")
}

fp"child.xsh".write(CHILD)
let gzip = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcbH\xcd\xc9\xc9\x07\x00\x86\xa6\x106\x05\x00\x00\x00"
let truncated = b"\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03\xcbH\xcd\xc9\xc9\x07\x00\x86\xa6"
let plain = b"not compressed\0\xff\n"
let odd = bytes.concat([b"\x5d\x05\0\0\0", b"\xff\xff\xff\xff\xff\xff\xff\xff", b"junk junk"])
print "auto gzip: ${run_child("auto", gzip, false)?}"
print "named gzip: ${run_child("gzip", gzip, false)?}"
print "list refuses gzip: ${run_child("xz,lzma", gzip, false)?}"
print "list passes gzip: ${run_child("xz,lzma", gzip, true)?}"
print "gzip passes plain: ${run_child("gzip", plain, true)?}"
print "auto refuses plain: ${run_child("auto", plain, false)?}"
print "empty passes: ${run_child("auto", b"", true)?}"
print "empty refused: ${run_child("zstd", b"", false)?}"
print "detected odd lzma: ${run_child("xz,lzma", odd, true)?}"
print "truncated gzip: ${run_child("gzip", truncated, false)?}"
for name in ["child.xsh", "out", "err"] { fp"{name}".remove()? }
