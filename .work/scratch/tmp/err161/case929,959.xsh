type Builder = proc(root: Path) [fs, error] -> Result[Unit]
type Open = proc(root: Path) -> Result[Unit]

proc narrow(build: Builder, root: Path) [error] -> Result[Unit] {
  build(root)
}

pure from_pure(build: Builder, root: Path) -> Int {
  let _ = build(root)
  1
}

proc excluded(build: Builder, root: Path) -> Result[Unit] {
  without fs {
    build(root)?
  }

  return
}

proc open_call(open: Open, root: Path) {
  open(root)
}

proc bounded(open: Open, root: Path) [fs, net, process, env, time, error] -> Result[Unit] {
  open(root)
}

proc through_inferred(open: Open, root: Path) [fs, net, process, env, time, error] -> Result[Unit] {
  open_call(open, root)
}
