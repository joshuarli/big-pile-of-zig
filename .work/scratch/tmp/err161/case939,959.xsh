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
