let root = fs.tempdir()?.host_path()?
proc show(r: Result[Unit], root: Path) {
  match r {
    Ok(_) => print "ok"
    Err(e) => print f"err {e.message.replace(f"{root}", with: "ROOT")}"
  }
}
proc text(label: Str, value: Str) -> Str {
  print f"eval {label}"
  return value
}
proc where(label: Str, value: Path) -> Path {
  print f"eval {label}"
  return value
}
let abc = fp"{root}/abc"
abc.write("abc")
let absent = fp"{root}/absent"
let md5 = "900150983cd24fb0d6963f7d28e17f72"
let sha1 = "a9993e364706816aba3e25717850c26c9cd0d89d"
let sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
let sha512 = "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
show(hash.verify_file(abc, md5: md5), root)
show(hash.verify_file(abc, sha1: sha1), root)
show(hash.verify_file(abc, sha256: sha256), root)
show(hash.verify_file(abc, sha512: sha512), root)
show(hash.verify_file(abc, md5: md5.upper()), root)
show(hash.verify_file(abc, md5: "00000000000000000000000000000000"), root)
show(hash.verify_file(abc, md5: "ABCDEF00000000000000000000000000"), root)
show(hash.verify_file(abc, sha1: "abc"), root)
show(hash.verify_file(abc, sha256: ""), root)
show(hash.verify_file(abc, md5: "90015098 cd24fb0d6963f7d28e17f72"), root)
show(hash.verify_file(abc, md5: "g00150983cd24fb0d6963f7d28e17f72"), root)
show(hash.verify_file(abc, md5: "é0150983cd24fb0d6963f7d28e17f72"), root)
show(hash.verify_file(absent, md5: "zz"), root)
show(hash.verify_file(root, sha1: sha1), root)
show(hash.verify_file("/nonexistent-bpoz297/x", sha1: sha1), root)
show(hash.verify_file(path: abc, sha1: sha1), root)
show(hash.verify_file(sha1: sha1, path: abc), root)
show(hash.verify_file(sha256: text("checksum", sha256), path: where("path", abc)), root)
show(hash.verify_file(where("path", abc), sha256: text("checksum", "bad")), root)
test.error_kind(hash.verify_file(abc, md5: "00"), "checksum-format")
test.error_kind(hash.verify_file(abc, md5: "00000000000000000000000000000000"), "checksum-mismatch")
test.error_kind(hash.verify_file(absent, md5: md5), "hash-read")
hash.verify_file(abc, sha1: sha1)?
print "verified"
hash.verify_file(abc, md5: "00000000000000000000000000000000")?
print "unreached"
