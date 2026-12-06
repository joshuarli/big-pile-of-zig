# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:478-494: a root returned from a nested block of a multi-worker par-map callback is closed with its worker.
type WorkerReturnedRoot = {root: FsRoot, path: Path}
proc returned_root() [fs, error] -> Result[WorkerReturnedRoot] {
  let _ = [0, 1] |> par-map(jobs: 4) { |item|
    if item == 0 {
      let root = fs.tempdir()?
      let root_path = root.host_path()?
      return {root, path: root_path}
    }
    item
  }
  fail "par-map callback return did not escape"
}
let returned = returned_root()?
let m = match returned.root.exists(p".") { Ok(_) => "ok", Err(e) => e.message }
print $m
print returned.path.exists()?
