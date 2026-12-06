# Origin: tests/xsh/stdlib/compression.xsh at the target, widened to every
# codec's file form, levels, integrity testing, metadata and the positional
# call core/curl.xsh makes. Encoded bytes differ between encoders, so only
# decoded bytes and file properties are shown, and encoded files are removed.
let plain = bytes.concat([b"hello hello hello compression round trip\n", b"hello hello hello compression round trip\n", b"\0\xff binary tail\n"])
let source = fp"plain.txt"
source.write(plain)
source.chmod(0o640)
for format in ["gzip", "bzip2", "xz", "lzma", "zstd"] {
  for level in [1, 6, 9] {
    let packed = fp"packed.{format}"
    let decoded = fp"decoded.{format}"
    compression.transform(source, packed, format, level:)?
    compression.transform(packed, null, format, decode: true, test: true)?
    compression.transform(packed, decoded, format, decode: true)?
    let same = decoded.read_bytes()? == plain
    let mode = fs.stat(decoded)?.mode % 0o1000
    print "$format level $level: same=$same mode=$mode"
    packed.remove()?
    decoded.remove()?
  }
}
compression.transform(source, fp"auto.gz", "gz")?
match compression.gzip_name(fp"auto.gz") {
  Ok(name) => print "gzip name: ${(name ?? fp"-").display()}"
  Err(e) => print "gzip name failed: $e.message"
}
compression.transform(source, fp"bare.gz", "gzip", metadata: false)?
match compression.gzip_name(fp"bare.gz") {
  Ok(name) => print "bare name: ${(name ?? fp"-").display()}"
  Err(e) => print "bare name failed: $e.message"
}
compression.transform(fp"bare.gz", fp"positional.txt", "gzip", true)
print "positional same=${fp"positional.txt".read_bytes()? == plain}"
compression.transform(fp"auto.gz", fp"positional.txt", "auto", decode: true, overwrite: true)?
print "overwrite same=${fp"positional.txt".read_bytes()? == plain}"
compression.transform(fp"auto.gz", null, "gzip", decode: true)?
for name in ["auto.gz", "bare.gz", "positional.txt", "plain.txt"] { fp"{name}".remove()? }
