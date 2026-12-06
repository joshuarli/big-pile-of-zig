let root = fs.tempdir()?.host_path()?
proc show(r: Result[Int], root: Path) {
  match r {
    Ok(v) => print f"ok {v}"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
proc showu(r: Result[Unit], root: Path) {
  match r {
    Ok(_) => print "ok"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
type Copied = {bytes: Int, blocks: Int}
proc showc(r: Result[Copied], root: Path) {
  match r {
    Ok(v) => print f"ok bytes={v.bytes} blocks={v.blocks}"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
proc dumpb(target: Path) {
  match target.read_bytes() {
    Ok(v) => {
      var parts: List[Str] = []
      var i = 0
      while i < v.len() {
        parts += [f"{v.byte_at(i) ?? -1}"]
        i += 1
      }
      print f"[{parts.join(" ")}]"
    }
    Err(_) => print "unreadable"
  }
}
let file = fp"{root}/image"
showu(bytes.resize(file, 4), root)
print (file.exists()?)
showu(bytes.resize(file, 4, exclusive: true), root)
showu(bytes.resize(file, -1, create: true), root)
showu(bytes.resize(file, 4, create: true, exclusive: true, regular: true), root)
dumpb(file)
showu(bytes.resize(file, 2, create: true, exclusive: true), root)
show(bytes.write_at(file, 0, b"ab"), root)
showu(bytes.resize(file, 6), root)
dumpb(file)
showu(bytes.resize(path: file, size: 1, regular: true), root)
dumpb(file)
let link = fp"{root}/link"
link.symlink(to: file)
showu(bytes.resize(link, 3), root)
showu(bytes.resize(p"/dev/null", 1, regular: true), root)
showu(bytes.resize(root, 1), root)
test.error_kind(bytes.resize(file, -1), "bytes-resize")
test.error_kind(bytes.resize(fp"{root}/absent", 1), "bytes-resize")
