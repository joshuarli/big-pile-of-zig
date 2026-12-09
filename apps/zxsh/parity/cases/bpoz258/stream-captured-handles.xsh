# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:294-373: a returned producer keeps the root or child it captured, through a nested producer and a bounded take that cancels it.
stream root_exists(root: FsRoot) [fs, error] -> Stream[Bool] {
  yield root.exists(p".")?
}
proc make_root_stream() [fs, error] -> Result[Stream[Bool]] {
  let root = fs.tempdir()?
  defer { assert root.exists(p".")? }
  return Ok(root_exists(root))
}
assert (make_root_stream()? |> collect()) == [true]
stream child_is_live(child: ProcessHandle) [process] -> Stream[Bool] {
  yield process.kill(child.pid, signal: "0") is Ok(_)
}
proc make_child_stream() [process, error] -> Result[Stream[Bool]] {
  let child = spawn run sleep 30 ?
  return Ok(child_is_live(child))
}
assert (make_child_stream()? |> collect()) == [true]
stream nested_return() [fs, error] -> Stream[Bool] {
  let inner = make_root_stream()?
  yield @inner
}
assert (nested_return() |> collect()) == [true]
let dir = fs.tempdir()?
let marker = fp"{dir.host_path()?}/marker"
stream root_exists_until_cancel(root: FsRoot, marker: Path) [fs, error] -> Stream[Bool] {
  defer {
    assert root.exists(p".")?
    marker.write_atomic("root-alive")?
  }
  yield root.exists(p".")?
  yield false
}
proc make_cancelled_stream(marker: Path) [fs, error] -> Result[Stream[Bool]] {
  let root = fs.tempdir()?
  return Ok(root_exists_until_cancel(root, marker))
}
let values = make_cancelled_stream(marker)? |> take(1) |> collect()
print values.len()
print marker.read_text()?
let bound = make_cancelled_stream(marker)?
let first = bound |> take(1)
print first.len()
