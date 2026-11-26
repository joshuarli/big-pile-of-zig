p"work".mkdir()
for level in [-131072, -5, 0, 1, 3, 6, 9, 12, 19, 22] {
  let packed = fp"work/zstd-{level}.zst"
  let decoded = fp"work/zstd-{level}.out"
  compression.transform(p"inputs/plain.bin", packed, "zstd", false, level)
  compression.transform(packed, decoded, "zstd", true)
  let digest = hash.sha256(decoded)?.hex()
  print f"zstd {level} {digest}"
}
