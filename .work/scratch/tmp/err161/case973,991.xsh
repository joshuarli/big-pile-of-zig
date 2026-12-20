type Builder = proc(root: Path, jobs: Int) [fs, error] -> Result[Str]

type Fields = {root: Path, jobs: Int}

proc build(root: Path, jobs: Int) [fs, error] -> Result[Str] {
  Ok("built")
}

proc main(roots: List[Path], fields: Fields) -> Result[Unit] {
  let chosen: Builder = build
  chosen(p"/a")?
  chosen(p"/a", "four")?
  chosen(p"/a", workers: 4)?
  let count: Int = chosen(p"/a", 4)?
  chosen(@roots)?
  chosen(...fields)?
  chosen.call(p"/a", 4)?
  return
}
