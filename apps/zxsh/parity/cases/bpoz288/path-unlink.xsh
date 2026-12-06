let root = fs.tempdir()?.host_path()?
proc show(label: Str, r: Result[Unit]) [io] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
fp"{root}/d".mkdir()
fp"{root}/f".write("f")
fp"{root}/e".mkdir()
fp"{root}/l".symlink(to: fp"{root}/e")
show("missing", fp"{root}/missing".unlink())
show("dir", fp"{root}/d".unlink())
show("file", fp"{root}/f".unlink())
print (fp"{root}/f".exists()?)
show("link to dir", fp"{root}/l".unlink())
print (fp"{root}/e".exists()?)
