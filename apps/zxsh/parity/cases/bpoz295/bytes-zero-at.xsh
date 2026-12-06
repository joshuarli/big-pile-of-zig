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
let data = fp"{root}/data.bin"
show(bytes.write_at(data, 0, b"abcdefgh", create: true), root)
show(bytes.zero_at(data, 2, 3), root)
dumpb(data)
show(bytes.zero_at(data, 6, 4), root)
dumpb(data)
show(bytes.zero_at(data, 10, 0), root)
dumpb(data)
show(bytes.zero_at(data, -1, 1), root)
show(bytes.zero_at(data, 0, -1), root)
show(bytes.zero_at(fp"{root}/absent", 0, 1), root)
show(bytes.zero_at(fp"{root}/created", 1, 2, create: true), root)
dumpb(fp"{root}/created")
show(bytes.zero_at(path: fp"{root}/created", offset: 0, length: 1, create: false, regular: true), root)
let link = fp"{root}/link"
link.symlink(to: data)
show(bytes.zero_at(link, 0, 1), root)
show(bytes.zero_at(p"/dev/null", 0, 1, regular: true), root)
show(bytes.zero_at(root, 0, 1), root)
test.error_kind(bytes.zero_at(data, -1, 1), "bytes-zero-at")
test.error_kind(bytes.zero_at(fp"{root}/absent", 0, 1), "bytes-zero-at")
