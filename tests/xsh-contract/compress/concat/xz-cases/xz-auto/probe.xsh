p"work".mkdir()
compression.transform(p"inputs/plain.bin", p"work/plain.xz", "xz", false, 6)
compression.transform(p"inputs/plain.bin", p"work/plain.lzma", "lzma", false, 6)
for name in ["plain.xz", "plain.lzma"] {
  let decoded = fp"work/{name}.out"
  compression.transform(fp"work/{name}", decoded, "xz,lzma", true)
  let digest = hash.sha256(decoded)?.hex()
  print f"candidate {name} {digest}"
}
compression.transform(p"work/plain.xz", p"work/auto.out", "auto", true)
print f"auto {hash.sha256(p"work/auto.out")?.hex()}"
