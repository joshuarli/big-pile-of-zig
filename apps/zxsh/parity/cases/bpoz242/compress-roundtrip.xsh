# Origin: archive.compress and archive.decompress in Rust XSH 2c92eebef
# (src/runtime/eval/lowered_run/module_archive.rs, crates/xsh-archive/src/file.rs).
# Every codec round-trips through a file and through bytes; formats come from
# the destination suffix, the source magic, the source suffix or the caller.
# Encoded bytes differ between encoders, so only decoded files are kept.
fp"payload.txt".write("alpha beta gamma\n")
for ext in ["gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "lzma", "tlz", "zst", "tzst"] {
  archive.compress(fp"payload.txt", fp"packed.{ext}")?
  archive.decompress(fp"packed.{ext}", fp"restored-{ext}.txt")?
  print f"{ext}: {archive.decompress_bytes(fp"packed.{ext}")?.utf8()?.trim()}"
  fp"packed.{ext}".remove()
}
archive.compress(fp"payload.txt", fp"gzip.bin", format: .Gzip, level: 1)?
archive.compress(fp"payload.txt", fp"bzip2.bin", format: .Bzip2, level: 1)?
archive.compress(fp"payload.txt", fp"xz.bin", format: .Xz, level: 0)?
archive.compress(fp"payload.txt", fp"lzma.bin", format: .Lzma, level: 9)?
archive.compress(fp"payload.txt", fp"zstd.bin", format: .Zstd, level: -5)?
archive.compress(fp"payload.txt", fp"zstd-max.bin", format: .Zstd, level: 22, collision: .Refuse)?
for name in ["gzip", "bzip2", "xz", "zstd", "zstd-max"] {
  archive.decompress(fp"{name}.bin", fp"sniffed-{name}.txt", format: .Auto)?
  print f"{name}: {archive.decompress_bytes(fp"{name}.bin", max_bytes: 17)?.len()}"
  fp"{name}.bin".remove()
}
print f"lzma: {archive.decompress_bytes(fp"lzma.bin", format: .Lzma)?.len()}"
fp"lzma.bin".remove()
archive.compress(fp"payload.txt", fp"twice.gz")?
archive.decompress(fp"twice.gz", fp"twice.txt")?
archive.compress(fp"restored-gz.txt", fp"twice.gz", collision: .Replace)?
archive.decompress(fp"twice.gz", fp"twice.txt", collision: .Replace)?
fp"twice.gz".remove()
fp"empty.txt".write("")
archive.compress(fp"empty.txt", fp"empty.zst")?
print f"empty: {archive.decompress_bytes(fp"empty.zst", max_bytes: 0)?.len()}"
fp"empty.zst".remove()
