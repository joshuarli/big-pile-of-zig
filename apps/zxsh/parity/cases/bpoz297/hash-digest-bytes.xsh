for data in [b"", b"abc", b"\x00\xff hello"] {
  print hash.md5(data).hex()
  print hash.sha1(data).hex()
  print hash.sha256(data).hex()
  print hash.sha512(data).hex()
  print hash.sha256(data).base64()
  print hash.md5(data).base64()
}
print (b"abc".md5().hex())
print (b"abc".sha1().hex())
print (b"abc".sha256().hex())
print (b"abc".sha512().base64())
let d: Digest = hash.sha256(b"abc")
print (d == b"abc".sha256())
print (d == hash.sha256(b"abd"))
print (d != hash.md5(b"abc"))
print hash.sha1(data: b"x").hex()
let digests = [hash.md5(b"a"), hash.md5(b"b")]
print digests[1].hex()
let record = {sum: hash.sha1(b"r")}
print record.sum.hex()
