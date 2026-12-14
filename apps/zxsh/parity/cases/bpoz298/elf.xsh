proc put_le(file: Path, offset: Int, value: Int, width: Int) [fs, error] {
  assert bytes.write_at(file, offset, bytes.pack_le(value, width)?)? == width
}

proc write_elf64_fixture(file: Path) [fs, error] {
  file.write(bytes.zero(1536)?)
  let ident = b"\x7fELF\x02\x01\x01\x03"
  assert bytes.write_at(file, 0, ident)? == ident.len()
  for field in [
    {at: 16, value: 3, width: 2},
    {at: 18, value: 62, width: 2},
    {at: 20, value: 1, width: 4},
    {at: 32, value: 64, width: 8},
    {at: 40, value: 768, width: 8},
    {at: 52, value: 64, width: 2},
    {at: 54, value: 56, width: 2},
    {at: 56, value: 3, width: 2},
    {at: 58, value: 64, width: 2},
    {at: 60, value: 3, width: 2},
  ] {
    put_le(file, field.at, field.value, field.width)
  }

  for program in [
    {at: 64, kind: 1, offset: 256, vaddr: 4194304, filesz: 512},
    {at: 120, kind: 2, offset: 512, vaddr: 4194560, filesz: 128},
    {at: 176, kind: 3, offset: 640, vaddr: 4194688, filesz: 24},
  ] {
    put_le(file, program.at, program.kind, 4)
    put_le(file, program.at + 8, program.offset, 8)
    put_le(file, program.at + 16, program.vaddr, 8)
    put_le(file, program.at + 32, program.filesz, 8)
  }

  for section in [
    {at: 832, kind: 6, offset: 512, size: 128, link: 2, entsize: 16},
    {at: 896, kind: 3, offset: 1280, size: 128, link: 0, entsize: 0},
  ] {
    put_le(file, section.at + 4, section.kind, 4)
    put_le(file, section.at + 24, section.offset, 8)
    put_le(file, section.at + 32, section.size, 8)
    put_le(file, section.at + 40, section.link, 4)
    put_le(file, section.at + 56, section.entsize, 8)
  }

  let strings = b"\0libc.musl-x86_64.so.1\0libprivate.so\0libdemo.so\0$ORIGIN/lib\0$ORIGIN\0"
  assert bytes.write_at(file, 1280, strings)? == strings.len()
  let dynamic = [
    {tag: 1, value: 1},
    {tag: 1, value: 23},
    {tag: 14, value: 37},
    {tag: 15, value: 48},
    {tag: 29, value: 60},
    {tag: 5, value: 4195328},
    {tag: 10, value: strings.len()},
    {tag: 0, value: 0},
  ]
  for index in range(dynamic.len()) {
    put_le(file, 512 + index * 16, dynamic[index].tag, 8)
    put_le(file, 512 + index * 16 + 8, dynamic[index].value, 8)
  }

  let interpreter = b"/lib/ld-musl-x86_64.so.1\0"
  assert bytes.write_at(file, 640, interpreter)? == interpreter.len()
}

let root = fs.tempdir()?.host_path()?
let plain = fp"{root}/plain"
plain.write(b"plain")
let p = elf.inspect(plain)?
print f"{p.type} {p.needed.len()}"
let bad = fp"{root}/bad"
bad.write(b"\x7fELF\x02\x01")
test.error_kind(elf.inspect(bad), "elf-malformed")
let object = fp"{root}/fixture.so"
write_elf64_fixture(object)
let info = elf.inspect(object)?
print (json.encode({type: info.type, class: info.class, endian: info.endian, machine: info.machine, interpreter: info.interpreter, soname: info.soname, needed: info.needed, rpath: info.rpath, runpath: info.runpath, flags: info.flags, dynamic_tags: info.dynamic_tags})?)
match elf.inspect(fp"{root}/missing") {
  Ok(_) => print "ok"
  Err(e) => print f"missing {e.message}"
}
test.error_kind(elf.inspect(fp"{root}/missing"), "elf-read")
match elf.inspect(bad) {
  Ok(_) => print "ok"
  Err(e) => print f"bad {e.message}"
}
let big = fp"{root}/big.o"
big.write(bytes.zero(52)?)
let _ = bytes.write_at(big, 0, b"\x7fELF\x01\x02\x01\x00")?
let _ = bytes.write_at(big, 16, bytes.pack_be(1, 2)?)?
let _ = bytes.write_at(big, 18, bytes.pack_be(3, 2)?)?
let big_info = elf.inspect(big)?
print (json.encode({type: big_info.type, class: big_info.class, endian: big_info.endian, machine: big_info.machine, os_abi: big_info.os_abi})?)
put_le(object, 208, 0, 8)
put_le(object, 920, 4000, 8)
match elf.inspect(object) {
  Ok(_) => print "ok"
  Err(e) => print f"both {e.message}"
}
