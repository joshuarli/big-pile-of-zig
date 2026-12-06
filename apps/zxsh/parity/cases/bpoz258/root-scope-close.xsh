# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:89,116,255,375: a temporary root closes when its creating scope ends, after that scope's defers, unless it moved outward.
var usable_in_defer = false
let first = {
  let root = fs.tempdir()?
  defer { usable_in_defer = root.exists(p".") ?? false }
  root.host_path()?
}
print $usable_in_defer
print first.exists()?
let collected = collect {
  {
    let a = fs.tempdir()?
    yield a.host_path()?
    let b = fs.tempdir()?
    yield b.host_path()?
  }
}
for entry in collected { print entry.exists()? }
var escaped: FsRoot? = null
{
  let root = fs.tempdir()?
  { escaped = root }
}
let kept = escaped.require(FsRoot)?
print kept.exists(p".")?
let kept_path = kept.host_path()?
kept.close()?
print kept_path.exists()?
proc make() [fs, error] -> Result[FsRoot] {
  let root = fs.tempdir()?
  root
}
let made = make()?
print made.exists(p".")?
let block = { fs.tempdir()? }
print block.exists(p".")?
let broken: FsRoot = loop {
  let root = fs.tempdir()?
  break root
}
print broken.exists(p".")?
