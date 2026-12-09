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
show(hash.digest_stdin("sha256"), root)
show(hash.digest_stdin("blake2b", length: 64), root)
show(hash.digest_stdin("nope"), root)
show(hash.digest_stdin(algorithm: "sha3", length: 1), root)
showsum(hash.checksum_stdin("crc"), root)
showsum(hash.checksum_stdin(algorithm: "sha1"), root)
