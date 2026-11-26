p"work".mkdir()
for level in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9] {
  let packed = fp"work/gzip-{level}.gz"
  let decoded = fp"work/gzip-{level}.out"
  compression.transform(p"inputs/plain.bin", packed, "gzip", false, level)
  compression.transform(packed, decoded, "gzip", true)
  let digest = hash.sha256(decoded)?.hex()
  print f"gzip {level} {digest}"
}
