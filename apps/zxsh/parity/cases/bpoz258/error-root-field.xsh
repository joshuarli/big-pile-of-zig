# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:19,53: an error payload can own a temporary root, and the matching arm keeps it live.
error RootError = Owned(root: FsRoot) | Unavailable
proc fail_with_root() [fs, error] -> Result[FsRoot, RootError] {
  if let Ok(root) = fs.tempdir() { fail .Owned(root:) } else { fail .Unavailable() }
}
var escaped: FsRoot? = null
match fail_with_root() {
  Ok(value) => { escaped = value }
  Err(failure) => {
    match failure {
      RootError.Owned {root} => escaped = root
      RootError.Unavailable => {}
    }
  }
}
let root = escaped.require(FsRoot)?
root.write(p"kept", "yes")?
print root.read_text(p"kept")?
print root.exists(p".")?
root.close()?
print (root.exists(p".") is Err(_))
