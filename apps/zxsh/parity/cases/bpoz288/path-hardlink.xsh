let root = fs.tempdir()?.host_path()?
proc show(label: Str, r: Result[Unit]) [io] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
fp"{root}/d".mkdir()
fp"{root}/a".write("z")
show("link", fp"{root}/a".hardlink(at: fp"{root}/h"))
print (fp"{root}/h".read_text()?)
fp"{root}/h".write("changed")
print (fp"{root}/a".read_text()?)
show("link exists", fp"{root}/a".hardlink(at: fp"{root}/h"))
show("link missing", fp"{root}/zz".hardlink(at: fp"{root}/h2"))
show("link dir", fp"{root}/d".hardlink(at: fp"{root}/h3"))
show("link into missing dir", fp"{root}/a".hardlink(at: fp"{root}/no/h"))
