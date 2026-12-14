let root = fs.open_root(p".")?
defer root.close()
for name in ["first", "second"] {
  let file = fp"{name}.out".require(RelPath)?
  root.write(file, if name == "first" { "first" } else { "second" })?
  print (fp"{name}.out".read_text()?)
}
for name in ["raw1", "raw2"] {
  let file = fp"{name}.out".require(RelPath)?
  root.write(file, data: if name == "raw1" { b"\x00\x01" } else { b"\x02\x03" })?
}
