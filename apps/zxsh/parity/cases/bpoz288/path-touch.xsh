let root = fs.tempdir()?.host_path()?
proc show(label: Str, r: Result[Unit]) [io] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
fp"{root}/d".mkdir()
show("new", fp"{root}/t".touch())
print (fp"{root}/t".exists()?)
show("no create", fp"{root}/u".touch(create: false))
print (fp"{root}/u".exists()?)
show("missing dir", fp"{root}/no/such".touch())
show("existing", fp"{root}/t".touch(create: false))
show("dir", fp"{root}/d".touch())
