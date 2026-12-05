let root = fs.cwd()?
let base = p".zxsh-cd-scope"
base.mkdir()?
fp"{base}/sub/inner".mkdir()?
fp"{base}/sub/note.txt".write("note\n")?
fp"{base}/plain.txt".write("plain\n")?

proc here() [fs, error] -> Result[Str] {
  fs.cwd()?.name()
}

proc nested() [fs, env, error, io] -> Result[Str] {
  cd (p"sub") {
    print ${here()?}
    print ${p"note.txt".read_text()?.trim()}
    p"made.txt".write("made")?
    cd (p"inner") {
      print ${here()?}
      return "returned"
    }
  }
  "unreachable"
}

cd (base) {
  print ${here()?}
  print ${nested()?}
  print ${p"sub/made.txt".exists()?}
  print ${p"made.txt".exists()?}
  for name in ["sub", "plain.txt"] {
    let entered: Result[Unit] = try {
      cd (name) { print ${here()?} }?
    }
    match entered {
      Ok(_) => print "entered"
      Err(error) => print $error.message
    }
  }
  let missing: Result[Unit] = try {
    cd (p"missing") { print "inside" }?
  }
  match missing {
    Ok(_) => print "ok"
    Err(error) => print $error.message
  }
  let value = cd (fp"{root}/{base}/sub") { p"note.txt".read_text()?.byte_len() }?
  print $value
  let failed: Result[Unit] = try {
    cd (p"sub") {
      defer { print ${here()?} }
      assert false, "boom"
    }?
  }
  match failed {
    Ok(_) => print "ok"
    Err(error) => print $error.message
  }
  print ${here()?}
}
print ${fs.cwd()? == root}
cd (p".zxsh-cd-scope-missing") { print "inside" }
print "after"
