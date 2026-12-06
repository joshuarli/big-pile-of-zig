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
showc(bytes.copy_file(src, dst), root)
dumpb(dst)
showc(bytes.copy_file(src, dst, source_offset: 6, dest_offset: 1, length: 2, create: false, truncate: false), root)
dumpb(dst)
showc(bytes.copy_file(src, dst, 8, 12), root)
dumpb(dst)
showc(bytes.copy_file(src, dst, 0, 0, 3, true, true), root)
dumpb(dst)
showc(bytes.copy_file(src, dst, 20), root)
showc(bytes.copy_file(src, fp"{root}/absent", create: false), root)
showc(bytes.copy_file(src, dst, -1), root)
showc(bytes.copy_file(src, dst, 0, -1), root)
showc(bytes.copy_file(src, dst, length: -1), root)
showc(bytes.copy_file(fp"{root}/absent", dst), root)
showc(bytes.copy_file(root, dst), root)
let big = fp"{root}/big"
showu(bytes.resize(big, 1025, create: true), root)
showc(bytes.copy_file(big, fp"{root}/bigcopy"), root)
let link = fp"{root}/link"
link.symlink(to: dst)
showc(bytes.copy_file(src, link), root)
showc(bytes.copy_file(link, fp"{root}/d6"), root)
test.error_kind(bytes.copy_file(src, link), "bytes-copy-file")
