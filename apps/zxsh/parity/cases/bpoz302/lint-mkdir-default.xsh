proc make(root: Path) {
  root.mkdir(
    parents: true,
  )
  root.mkdir(parents: false)
}

make(p"target")
