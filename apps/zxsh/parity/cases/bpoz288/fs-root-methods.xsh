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
data("read", root.read_bytes(p"data"))
data("read missing", root.read_bytes(p"missing"))
data("read dir", root.read_bytes(p"."))
show("mkdir", root.mkdir(p"child"))
show("mkdir again", root.mkdir(p"child"))
show("mkdir nested", root.mkdir(p"a/b"))
show("mkdir parents", root.mkdir(p"a/b", parents: true))
show("mkdir parents again", root.mkdir(p"a/b", parents: true))
show("mkdir mode", root.mkdir(p"m", mode: 0o700))
print (fs.stat(fp"{base}/m")?.mode % 0o1000)
show("mkdir over file", root.mkdir(p"data/x", parents: true))
show("symlink", root.symlink(target: p"data", path: p"link"))
link("readlink", root.readlink(p"link"))
show("symlink exists", root.symlink(target: p"data", path: p"link"))
show("symlink over", root.symlink(target: p"other", path: p"link", overwrite: true))
link("readlink over", root.readlink(p"link"))
show("symlink nested", root.symlink(target: p"/abs", path: p"x/y/l"))
show("symlink parents", root.symlink(target: p"/abs", path: p"x/y/l", parents: true))
link("readlink nested", root.readlink(p"x/y/l"))
link("readlink file", root.readlink(p"data"))
link("readlink missing", root.readlink(p"nope"))
