let root = fs.tempdir()?.host_path()?
proc show(label: Str, r: Result[Unit]) [io] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
fp"{root}/d".mkdir()
fp"{root}/d/x".write("x")
fp"{root}/e".mkdir()
fp"{root}/f".write("f")
fp"{root}/l".symlink(to: fp"{root}/e")
show("nonempty", fp"{root}/d".remove_dir())
show("missing", fp"{root}/missing".remove_dir())
show("file", fp"{root}/f".remove_dir())
show("link", fp"{root}/l".remove_dir())
show("link slash", p"{root}/l/".remove_dir())
show("empty", fp"{root}/e".remove_dir())
print (fp"{root}/e".exists()?)
