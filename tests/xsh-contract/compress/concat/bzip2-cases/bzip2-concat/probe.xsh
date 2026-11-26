p"work".mkdir()
compression.transform(p"inputs/first.txt", p"work/first.bz2", "bzip2", false, 1)
compression.transform(p"inputs/second.txt", p"work/second.bz2", "bzip2", false, 9)
let both = bytes.concat([p"work/first.bz2".read_bytes()?, p"work/second.bz2".read_bytes()?])
p"work/both.bz2".write(both)
compression.transform(p"work/both.bz2", p"work/both.out", "bzip2", true)
print f"concat {hash.sha256(p"work/both.out")?.hex()}"
