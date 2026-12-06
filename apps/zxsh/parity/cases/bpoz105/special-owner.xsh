# Origin: special files and stored owners in Rust XSH 2c92eebef
# (crates/xsh-archive/src/extract.rs, tests/extract.rs and tests/rooted.rs):
# without privilege a device node or a foreign owner is a kernel refusal, an
# Io failure that publishes nothing; FIFOs and directories are created.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
# One member of a hand-written ustar archive: `kind` is the type flag ("0"
# file, "1" hard link, "2" symlink, "g" pax global header).
type TarMember = {name: Str, kind: Str, link: Str, data: Bytes}

type ZipFile = {name: Str, data: Bytes}

# `value` as `digits` octal digits and the NUL that ends a ustar number.
pure tar_octal(value: Int, digits: Int) -> Str {
  var rest = value
  var text = ""
  for _ in range(digits) {
    text = f"{rest % 8}{text}"
    rest = rest / 8
  }

  f"{text}\0"
}

# The bytes `length` occupies in a tar archive, which stores data in 512-byte blocks.
pure tar_blocks(length: Int) -> Int {
  (length + 511) / 512 * 512
}

# Overwrites the bytes of `file` from `offset` with `data`.
proc put(file: Path, offset: Int, data: Bytes) [fs, error] {
  assert bytes.write_at(file, offset, data)? == data.len()
}

# Writes `members` as a ustar archive byte by byte, so an archive can name
# members that `archive.create` refuses to produce.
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
      # The checksum is computed over a header whose checksum field is spaces.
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


# Recomputes the ustar checksum of the first header of `file` after its fields changed.
proc rewrite_checksum(file: Path) [fs, error] {
  put(file, 148, bytes.from_text("        "))
  let header = bytes.read_at(file, 0, 512)?
  var checksum = 0
  for index in range(512) {
    checksum += header.byte_at(index) ?? 0
  }

  put(file, 148, bytes.from_text(tar_octal(checksum, 7)))
}

proc device_numbers(file: Path) [fs, error] {
  put(file, 329, bytes.from_text(tar_octal(1, 7)))
  put(file, 337, bytes.from_text(tar_octal(3, 7)))
  rewrite_checksum(file)
}
write_tar(p"device.tar", [{name: "dev/null", kind: "3", link: "", data: b""}])
device_numbers(p"device.tar")
show("device refused", archive.extract(p"device.tar", p"device", .Tar))
show("device create", archive.extract(p"device.tar", p"device-made", .Tar, special: .Create))
write_tar(p"block.tar", [{name: "disk", kind: "4", link: "", data: b""}])
device_numbers(p"block.tar")
show("block create", archive.extract(p"block.tar", p"block-made", .Tar, special: .Create))
write_tar(
  p"owned.tar",
  [
    {name: "dir/file.txt", kind: "0", link: "", data: b"data\n"},
    {name: "dir/pipe", kind: "6", link: "", data: b""},
  ],
)
show("ignore owner", archive.extract(p"owned.tar", p"ignored", .Tar, special: .Create))
show("apply owner", archive.extract(p"owned.tar", p"applied", .Tar, special: .Create, ownership: .Apply))
run sh -c "ls -a | sort; ls ignored/dir | sort"
