proc show(tag: Str, status, out: Path, err: Path) [fs, io, error] {
  print $tag
  print ${status.exit_code() ?? -1}
  print ${out.read_bytes() ?? b"<err>"}
  print ${err.read_bytes() ?? b"<err>"}
}
proc main() [fs, process, io, error] {
  let dir = fp".work/tmp/process-probe-dir"
  dir.mkdir(exist_ok: true)?
  let out = fp"{dir}/out"
  let err = fp"{dir}/err"
  out.write_bytes(b"")?
  err.write_bytes(b"")?
  let plan = process.command_argv(p"/bin/sh", ["chosen", "-c", "printf '%s:%s' \"$0\" \"$FLAG\"; cat; printf err >&2; exit 7"], dir, {FLAG: "value"}, b"input", out, err)
  let status = process.run(plan)?
  print ${status.exit_code() ?? -1}
  print ${out.read_bytes()?}
  print ${err.read_bytes()?}
}
