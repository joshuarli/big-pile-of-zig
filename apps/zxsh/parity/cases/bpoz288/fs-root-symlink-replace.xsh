let root = fs.tempdir()?
let base = f"{root.host_path()?}"
proc show(label: Str, r: Result[Unit]) [io] {
  match r {
    Ok(_) => print f"{label}: ok"
    Err(e) => print f"{label}: err {e.message.replace(base, with: "ROOT")}"
  }
}
proc data(label: Str, r: Result[Bytes]) [io] {
  match r {
    Ok(b) => print f"{label}: ok {b.len()}"
    Err(e) => print f"{label}: err {e.message.replace(base, with: "ROOT")}"
  }
}
proc link(label: Str, r: Result[Path]) [io] {
  match r {
    Ok(p) => print f"{label}: ok {p}"
    Err(e) => print f"{label}: err {e.message.replace(base, with: "ROOT")}"
  }
}
root.write(p"data", b"payload")?
root.mkdir(p"dir")?
show("over file default", root.symlink(target: p"t2", path: p"data"))
link("after", root.readlink(p"data"))
show("link1", root.symlink(target: p"t1", path: p"l1"))
show("over link no", root.symlink(target: p"t3", path: p"l1", overwrite: false))
link("after", root.readlink(p"l1"))
show("over link yes", root.symlink(target: p"t4", path: p"l1", overwrite: true))
link("after", root.readlink(p"l1"))
show("nested no parents", root.symlink(target: p"t", path: p"q/r/l", parents: false))
show("over dir", root.symlink(target: p"t", path: p"dir"))
show("over dir yes", root.symlink(target: p"t", path: p"dir", overwrite: true))
show("mkdir dot", root.mkdir(p"."))
show("mkdir parents dot", root.mkdir(p".", parents: true))
show("mkdir mode parents", root.mkdir(p"pm/a", mode: 0o700, parents: true))
print (fs.stat(fp"{base}/pm")?.mode % 0o1000) (fs.stat(fp"{base}/pm/a")?.mode % 0o1000)
show("mkdir bad mode", root.mkdir(p"bm", mode: 0o70000))
show("mkdir neg mode", root.mkdir(p"bn", mode: -1))
