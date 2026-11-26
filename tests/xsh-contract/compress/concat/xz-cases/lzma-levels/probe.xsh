p"work".mkdir()
for level in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9] {
  let packed = fp"work/lzma-{level}.lzma"
  let decoded = fp"work/lzma-{level}.out"
  compression.transform(p"inputs/plain.bin", packed, "lzma", false, level)
  compression.transform(packed, decoded, "xz,lzma", true)
  let digest = hash.sha256(decoded)?.hex()
  print f"lzma {level} {digest}"
}
