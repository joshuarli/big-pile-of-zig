let root = fs.open_root(p".")?
root.mkdir(p"sticky".require(RelPath)?, mode: 0o1755)
root.mkdir(p"wide".require(RelPath)?, mode: 0o777)
root.mkdir(p"a/b/c".require(RelPath)?, mode: 0o1750, parents: true)
root.mkdir(p"a/b/d".require(RelPath)?, mode: 0o700, parents: true)
root.mkdir(p"default".require(RelPath)?)
root.mkdir(p"nested/default".require(RelPath)?, parents: true)
root.symlink(target: p"missing", path: p"links/target".require(RelPath)?)
for name in ["sticky", "wide", "a", "a/b", "a/b/c", "a/b/d", "default", "nested", "nested/default", "links"] {
  let mode = fs.stat(name as Path)?.mode.bit_and(0o7777)
  print "${name} ${mode}"
}
