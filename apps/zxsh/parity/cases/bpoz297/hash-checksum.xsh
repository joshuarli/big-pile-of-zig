let root = fs.tempdir()?.host_path()?
proc show(r: Result[Digest], root: Path) {
  match r {
    Ok(v) => print f"ok {v.hex()}"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
type Sum = {checksum: Int, size: Int}
proc showsum(r: Result[Sum], root: Path) {
  match r {
    Ok(v) => print f"ok {v.checksum} {v.size}"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
let abc = fp"{root}/abc"
abc.write("abc")
let empty = fp"{root}/empty"
empty.write("")
let big = fp"{root}/big"
let _ = bytes.write_at(big, 0, bytes.zero(70000)?, create: true)?
let mixed = fp"{root}/mixed"
let _ = bytes.write_at(mixed, 0, b"\xff\x00\x80hello world\n\xfe", create: true)?
for algorithm in ["crc", "crc32b", "bsd", "sysv"] {
  showsum(hash.checksum(abc, algorithm), root)
  showsum(hash.checksum(empty, algorithm), root)
  showsum(hash.checksum(big, algorithm), root)
  showsum(hash.checksum(mixed, algorithm), root)
}
showsum(hash.checksum(abc, "md5"), root)
showsum(hash.checksum(abc, "crc32"), root)
showsum(hash.checksum(fp"{root}/absent", "md5"), root)
showsum(hash.checksum(root, "crc"), root)
showsum(hash.checksum(path: abc, algorithm: "bsd"), root)
test.error_kind(hash.checksum(abc, "md5"), "hash-algorithm")
test.error_kind(hash.checksum(fp"{root}/absent", "crc"), "hash-read")
