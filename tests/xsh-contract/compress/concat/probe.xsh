p"work".mkdir()
compression.transform(p"inputs/first.txt", p"work/first.gz", "gzip", false, 6)
compression.transform(p"inputs/second.txt", p"work/second.gz", "gzip", false, 6)
let both = bytes.concat([p"work/first.gz".read_bytes()?, p"work/second.gz".read_bytes()?])
p"work/both.gz".write(both)
compression.transform(p"work/both.gz", p"work/both.out", "gzip", true)
let digest = hash.sha256(p"work/both.out")?.hex()
print f"concat {digest}"
