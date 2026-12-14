# A temporary sibling of a 255-byte name keeps only the leading 243 bytes.
var leaf = ""
for _ in range(255) { leaf = leaf + "a" }
tempdir root {
  let dest = fp"{root}/{leaf}"
  let sibling = fs.temp_sibling(dest)?
  let name = sibling.name()
  print (name.byte_len())
  print (name.starts_with(".aaaa"))
  print (name.ends_with(".tmp"))
  atomically replace dest as partial {
    partial.write("body")
  }
  print (dest.read_text()?)
}
