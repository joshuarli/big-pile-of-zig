p"work".mkdir()
compression.transform(p"inputs/plain.bin", p"work/named.gz", "gzip", false, 6, false, true)
let name = compression.gzip_name(p"work/named.gz")?
if name == null {
  print "name none"
} else {
  print f"name {name}"
}
let decoded = p"work/decoded.bin"
compression.transform(p"work/named.gz", decoded, "gzip", true)
let digest = hash.sha256(decoded)?.hex()
print f"decoded {digest}"
