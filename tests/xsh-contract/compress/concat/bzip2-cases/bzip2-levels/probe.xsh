p"work".mkdir()
for level in [1, 2, 3, 4, 5, 6, 7, 8, 9] {
  let packed = fp"work/plain-{level}.bz2"
  let decoded = fp"work/plain-{level}.out"
  compression.transform(p"inputs/plain.bin", packed, "bzip2", false, level)
  compression.transform(packed, decoded, "auto", true)
  print f"bzip2 {level} {hash.sha256(decoded)?.hex()}"
}
