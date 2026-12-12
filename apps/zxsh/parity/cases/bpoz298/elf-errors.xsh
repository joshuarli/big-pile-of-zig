let root = fs.tempdir()?.host_path()?
let file = fp"{root}/bad"
for raw in [b"\x7fELF", b"\x7fELF\x03\x01\x01\x00\0\0\0\0\0\0\0\0", b"\x7fELF\x02\x03\x01\x00\0\0\0\0\0\0\0\0", b"\x7fELF\x02\x01\x01\x00\0\0\0\0\0\0\0\0"] {
 file.write(raw)
 match elf.inspect(file) {
  Ok(_) => print "ok"
  Err(e) => print $e.message
 }
 test.error_kind(elf.inspect(file), "elf-malformed")
}
