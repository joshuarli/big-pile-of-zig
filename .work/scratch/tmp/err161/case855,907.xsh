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

proc fits(root: Path) [fs] -> Result[Unit] {
  return
}

pure double(n: Int) -> Int {
  n * 2
}

proc select(dynamic: Proc, flag: Bool) -> Result[Unit] {
  let a: Builder = fetch
  let b: Builder = unrestricted
  let c: Builder = relabeled
  let d: Builder = retyped
  let e: Builder = other_result
  let f: Builder = wider
  let g: Builder = collecting
  let h: Builder = double
  let i: Scale = fits
  let j: Builder = dynamic
  let k: Builder = if flag { fits } else { fetch }
  return
}
