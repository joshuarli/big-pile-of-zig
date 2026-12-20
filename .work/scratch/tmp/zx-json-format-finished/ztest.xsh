let file = p".work/tmp/hello"
file.write("hello")
for format in ["zlib","deflate-raw"] {
  let target = p".work/tmp/pack"
  compression.transform(file, target, format, overwrite: true)
  print (target.read_bytes()?.hex())
}
