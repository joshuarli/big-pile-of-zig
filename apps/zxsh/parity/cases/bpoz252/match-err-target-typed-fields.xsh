error ArchiveError =
  Unsafe(entry: Path, format: Str) |
  Open(target: Path)

proc extract(which: Int) [error] -> Result[Int, ArchiveError] {
  if which == 0 { return Err(ArchiveError.Unsafe(entry: p"../evil", format: "tar")) }
  if which == 1 { return Err(ArchiveError.Open(p"missing.tar")) }
  Ok(which)
}

for which in [0, 1, 2] {
  match extract(which) {
    Err(.Unsafe {entry, format, ..}) => {
      print f"unsafe {entry}"
      print ${format == "tar"}
    }
    other => print f"other {other is Ok(_)}"
  }
  match extract(which) {
    Err(.Open {target}) => print f"open {target}"
    Err(.Unsafe) => print "unsafe"
    Ok(value) => print f"ok {value}"
  }
  match extract(which) {
    Err(.Unsafe {entry: member, ..}) => print f"member {member}"
    else => print "else"
  }
}
