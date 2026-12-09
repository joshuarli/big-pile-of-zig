var saved = p"."
tempdir scratch {
  print ${scratch.exists()?}
  print ${scratch.is_dir()?}
  fp"{scratch}/note.txt".write("hi")?
  print ${fp"{scratch}/note.txt".read_text()?}
  saved = scratch
}
print ${saved.exists()?}

p"stage".write("plain file")?
tempdir stage at p"stage" {
  print $stage
  print ${stage.is_dir()?}
  fp"{stage}/inner".mkdir()?
}
print ${p"stage".exists()?}

tempdir deep at p"outer/middle/leaf" {
  print ${deep.is_dir()?}
}
print ${p"outer/middle".exists()?}
print ${p"outer/middle/leaf".exists()?}

let count = tempdir work {
  fp"{work}/a".write("1")?
  fp"{work}/b".write("22")?
  fp"{work}/a".read_text()?.byte_len() + fp"{work}/b".read_text()?.byte_len()
}?
print $count

let named = tempdir named at "text-stage" { named.name() }?
print $named
print ${p"text-stage".exists()?}

tempdir ordered {
  defer { print ${ordered.exists()?} }
  print "body"
}

proc sized() [fs, error] -> Result[Int] {
  tempdir local { 3 }
}
print ${sized()?}

proc leaf(target: Path) [fs, error] -> Result[Str] {
  tempdir local at target { local.name() }
}
print ${leaf(p"leaf-target")?}
print ${p"leaf-target".exists()?}

proc early() [fs, error] -> Result[Path] {
  tempdir local at p"early" {
    return Ok(local)
  }
  Ok(p"unreachable")
}
let returned = early()?
print $returned
print ${returned.exists()?}

var failed_at = p"."
let failed: Result[Unit] = try {
  tempdir broken at p"broken" {
    failed_at = broken
    assert false, "boom"
  }?
}
match failed {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
print ${failed_at.exists()?}

p"scoped".mkdir()?
cd (p"scoped") {
  tempdir inside at p"inner" {
    print ${fs.cwd()?.name()}
    print ${p"inner".is_dir()?}
  }
}
print ${p"scoped".exists()?}
print ${p"scoped/inner".exists()?}
