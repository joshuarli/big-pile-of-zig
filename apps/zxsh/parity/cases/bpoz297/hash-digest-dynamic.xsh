let d = hash.sha256(b"abc")
let x: Any = d
print (x is Digest)
print (x is Bytes)
print x.require(Digest)?.hex()
print ([d, hash.md5(b"")] == [b"abc".sha256(), hash.md5(b"")])
let maybe: Digest? = null
print (maybe == null)
let r: Result[Digest] = Ok(d)
match r {
  Ok(v) => print v.base64()
  Err(_) => print "err"
}
