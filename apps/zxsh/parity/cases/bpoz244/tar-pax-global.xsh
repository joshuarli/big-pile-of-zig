type TarMember = {name: Str, kind: Str, link: Str, data: Bytes}

pure tar_octal(value: Int, digits: Int) -> Str {
  var rest = value
  var text = ""
  for _ in range(digits) {
    text = f"{rest % 8}{text}"
    rest = rest / 8
  }

  f"{text}\0"
}

pure tar_blocks(length: Int) -> Int {
  (length + 511) / 512 * 512
}

proc put(file: Path, offset: Int, data: Bytes) [fs, error] {
  assert bytes.write_at(file, offset, data)? == data.len()
}

proc write_tar(tarball: Path, members: List[TarMember]) [fs, error] {
  var size = 1024
  for member in members {
    size += 512 + tar_blocks(member.data.len())
  }

  tarball.write(bytes.zero(size)?)
  var header = 0
  for member in members {
    let fields = [
      {at: 0, text: member.name},
      {at: 100, text: tar_octal(0o644, 7)},
      {at: 108, text: tar_octal(0, 7)},
      {at: 116, text: tar_octal(0, 7)},
      {at: 124, text: tar_octal(member.data.len(), 11)},
      {at: 136, text: tar_octal(0, 11)},
      {at: 148, text: "        "},
      {at: 156, text: member.kind},
      {at: 157, text: member.link},
      {at: 257, text: "ustar\0"},
      {at: 263, text: "00"},
    ]
    for field in fields {
      if field.text != "" {
        put(tarball, header + field.at, bytes.from_text(field.text))
      }
    }

    let written = bytes.read_at(tarball, header, 512)?
    var checksum = 0
    for index in range(512) {
      checksum += written.byte_at(index) ?? 0
    }

    put(tarball, header + 148, bytes.from_text(tar_octal(checksum, 7)))
    if ! member.data.is_empty() {
      put(tarball, header + 512, member.data)
    }

    header += 512 + tar_blocks(member.data.len())
  }
}

let tarball = p"global.tar"
write_tar(
  tarball,
  [
    {name: "pax_global_header", kind: "g", link: "", data: b"17 comment=hello\n"},
    {name: "payload.txt", kind: "0", link: "", data: b"payload\n"},
  ],
)

let entries = archive.list(tarball, .Tar)?.collect()
assert entries.len() == 1
assert entries[0].path == p"payload.txt"
let paths = [entry.path.display() for entry in archive.list(tarball, .Tar)?]
assert paths.join(",") == "payload.txt"
let e = entries[0]
print f"{e.path.display()} size={e.size ?? 0} mode={e.mode ?? 0} modified={e.modified ?? -1} uid={e.uid ?? 0} gid={e.gid ?? 0}"
assert e.kind == .File
assert e.link_name == null and e.device_major == null and e.device_minor == null
