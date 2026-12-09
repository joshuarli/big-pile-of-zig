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
let zeros = fp"{root}/zeros"
let _ = bytes.write_at(zeros, 0, bytes.zero(129)?, create: true)?
for algorithm in ["md5", "sha1", "sha224", "sha256", "sha384", "sha512", "blake2b", "shake128", "shake256", "sm3", "blake3"] {
  print $algorithm
  show(hash.digest_file(abc, algorithm), root)
  show(hash.digest_file(empty, algorithm), root)
  show(hash.digest_file(zeros, algorithm), root)
}
for bits in [224, 256, 384, 512, 0, 128] {
  show(hash.digest_file(abc, "sha3", length: bits), root)
}
for bits in [8, 128, 256, 504, 512, 0, 9, 520, -8] {
  show(hash.digest_file(abc, "blake2b", length: bits), root)
}
for bits in [1, 3, 8, 12, 1000, -1] {
  show(hash.digest_file(abc, "shake128", length: bits), root)
  show(hash.digest_file(abc, "shake256", length: bits), root)
}
for bits in [8, 512, 1024, 9, -8] {
  show(hash.digest_file(abc, "blake3", length: bits), root)
}
show(hash.digest_file(abc, "sm3", length: 256), root)
show(hash.digest_file(abc, "md5", length: 99), root)
show(hash.digest_file(abc, "crc"), root)
show(hash.digest_file(abc, "SHA256"), root)
show(hash.digest_file(fp"{root}/absent", "nope"), root)
show(hash.digest_file(root, "sha256"), root)
show(hash.digest_file(path: abc, algorithm: "sha1", length: 0), root)
test.error_kind(hash.digest_file(abc, "crc"), "hash-algorithm")
test.error_kind(hash.digest_file(abc, "sha3"), "hash-length")
test.error_kind(hash.digest_file(fp"{root}/absent", "md5"), "hash-read")
