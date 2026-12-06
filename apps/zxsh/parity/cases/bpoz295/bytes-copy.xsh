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
let src = fp"{root}/src"
src.write("abcdefghij")
let dst = fp"{root}/dst"
showc(bytes.copy(src, dst), root)
dumpb(dst)
showc(bytes.copy(src, dst), root)
showc(bytes.copy(src, dst, 3, overwrite: true), root)
dumpb(dst)
showc(bytes.copy(src, dst, 2, 2, 1, 0, true), root)
dumpb(dst)
showc(bytes.copy(src, fp"{root}/d2", block_size: 4, count: 1, skip: 1, seek: 2), root)
dumpb(fp"{root}/d2")
showc(bytes.copy(src, fp"{root}/d3", 4, 0), root)
dumpb(fp"{root}/d3")
showc(bytes.copy(src, fp"{root}/d4", 4, skip: 5), root)
dumpb(fp"{root}/d4")
showc(bytes.copy(src, dst, 0), root)
showc(bytes.copy(src, dst, -1), root)
showc(bytes.copy(src, dst, 4, -1), root)
showc(bytes.copy(src, dst, 4, skip: -1), root)
showc(bytes.copy(src, dst, 4, seek: -1), root)
showc(bytes.copy(fp"{root}/absent", dst), root)
showc(bytes.copy(root, dst), root)
let link = fp"{root}/link"
link.symlink(to: src)
showc(bytes.copy(link, fp"{root}/d5"), root)
let dlink = fp"{root}/dlink"
dlink.symlink(to: fp"{root}/nowhere")
showc(bytes.copy(src, dlink, overwrite: true), root)
showc(bytes.copy(src, fp"{root}/missing/dir"), root)
test.error_kind(bytes.copy(src, dst), "bytes-copy")
