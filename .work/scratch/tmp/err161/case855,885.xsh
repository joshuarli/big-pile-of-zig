type Builder = proc(root: Path) [fs, error] -> Result[Unit]
type Scale = pure(n: Int) -> Int

proc fetch(root: Path) [fs, net, error] -> Result[Unit] {
  return
}

proc unrestricted(root: Path) [io, error] -> Result[Unit] {
  return
}

proc relabeled(dir: Path) [fs, error] -> Result[Unit] {
  return
}

proc retyped(root: Str) [fs, error] -> Result[Unit] {
  return
}

proc other_result(root: Path) [fs, error] -> Result[Int] {
  Ok(1)
}

proc wider(root: Path, jobs: Int = 1) [fs, error] -> Result[Unit] {
  return
}

proc collecting(...roots: List[Path]) [fs, error] -> Result[Unit] {
  return
}

