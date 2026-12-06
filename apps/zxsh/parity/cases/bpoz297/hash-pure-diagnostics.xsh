type Sum = {checksum: Int, size: Int}
pure a(p: Path) -> Result[Digest] { return hash.sha256(p) }
pure b(p: Path) -> Result[Digest] { return hash.digest_file(p, "md5") }
pure c() -> Result[Digest] { return hash.digest_stdin("md5") }
pure d(p: Path) -> Result[Sum] { return hash.checksum(p, "crc") }
pure e() -> Result[Sum] { return hash.checksum_stdin("crc") }
pure f(p: Path) -> Result[Unit] { return hash.verify_file(p, md5: "x") }
print "unreached"
