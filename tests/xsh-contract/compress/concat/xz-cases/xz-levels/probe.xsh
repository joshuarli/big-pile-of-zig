p"work".mkdir()
for level in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9] {
  let packed = fp"work/xz-{level}.xz"
  let decoded = fp"work/xz-{level}.out"
  compression.transform(p"inputs/plain.bin", packed, "xz", false, level)
  compression.transform(packed, decoded, "auto", true)
  let digest = hash.sha256(decoded)?.hex()
  print f"xz {level} {digest}"
}
