# Origin: extraction policy, links and budgets in Rust XSH 2c92eebef
# (crates/xsh-archive/src/extract.rs, tests/xsh/stdlib/archive.xsh): escaping
# names and links, link policies, hard links with stripped targets, repeated
# names, special files, mode bits and extraction limits. write_tar and its
# helpers are tests/xsh/stdlib/archive.xsh's.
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

write_tar(p"parent.tar", [{name: "../evil", kind: "0", link: "", data: b"bad"}])
write_tar(p"absolute.tar", [{name: "/evil", kind: "0", link: "", data: b"bad"}])
write_tar(p"symlink.tar", [{name: "link", kind: "2", link: "../evil", data: b""}])
show("parent", archive.extract(p"parent.tar", p"bad-parent", .Tar))
show("absolute", archive.extract(p"absolute.tar", p"bad-absolute", .Tar))
show("symlink", archive.extract(p"symlink.tar", p"bad-symlink", .Tar))
write_tar(
  p"policy.tar",
  [
    {name: "dir/file.txt", kind: "0", link: "", data: b"data\n"},
    {name: "dir/up", kind: "2", link: "..", data: b""},
    {name: "dir/absolute", kind: "2", link: "/etc/hostname", data: b""},
  ],
)
show("contained", archive.extract(p"policy.tar", p"default", .Tar))
show("refused", archive.extract(p"policy.tar", p"refused", .Tar, links: .Refuse))
show("verbatim", archive.extract(p"policy.tar", p"verbatim", .Tar, links: .Verbatim))
print (p"verbatim/dir/absolute".readlink()?.display())
write_tar(
  p"hard.tar",
  [
    {name: "pkg-1.0/source.txt", kind: "0", link: "", data: b"shared\n"},
    {name: "pkg-1.0/copy.txt", kind: "1", link: "pkg-1.0/source.txt", data: b""},
  ],
)
show("hard", archive.extract(p"hard.tar", p"hard", .Tar))
show("hard stripped", archive.extract(p"hard.tar", p"hard-stripped", .Tar, strip_components: 1))
show("hard refused", archive.extract(p"hard.tar", p"hard-refused", .Tar, links: .Refuse))
show("hard filtered", archive.extract(p"hard.tar", p"hard-filtered", .Tar, members: [p"pkg-1.0/copy.txt"]))
run sh -c "ls -i hard-stripped | sort -k2 | awk '{print $1}' | uniq | wc -l | tr -d ' '"
write_tar(p"orphan.tar", [{name: "copy.txt", kind: "1", link: "missing.txt", data: b""}])
show("orphan", archive.extract(p"orphan.tar", p"orphan", .Tar))
write_tar(
  p"twice.tar",
  [{name: "a.txt", kind: "0", link: "", data: b"first\n"}, {name: "a.txt", kind: "0", link: "", data: b"second\n"}],
)
show("twice", archive.extract(p"twice.tar", p"twice", .Tar))
show("twice replace", archive.extract(p"twice.tar", p"twice-replace", .Tar, collision: .Replace))
print (p"twice-replace/a.txt".read_text()?)
write_tar(
  p"shadow.tar",
  [{name: "a", kind: "2", link: "b", data: b""}, {name: "a/x", kind: "0", link: "", data: b"x"}],
)
show("parent link", archive.extract(p"shadow.tar", p"shadow", .Tar))
write_tar(p"fifo.tar", [{name: "pipe", kind: "6", link: "", data: b""}])
show("fifo refused", archive.extract(p"fifo.tar", p"fifo", .Tar))
show("fifo created", archive.extract(p"fifo.tar", p"fifo-made", .Tar, special: .Create))
run sh -c "test -p fifo-made/pipe && echo fifo"
write_tar(p"odd.tar", [{name: "odd", kind: "Z", link: "", data: b""}])
show("odd", archive.extract(p"odd.tar", p"odd", .Tar))
write_tar(p"modes.tar", [{name: "setuid", kind: "0", link: "", data: b"x"}])
put(p"modes.tar", 100, bytes.from_text(tar_octal(0o4755, 7)))
rewrite_checksum(p"modes.tar")
show("plain modes", archive.extract(p"modes.tar", p"plain-modes", .Tar))
show("exact modes", archive.extract(p"modes.tar", p"exact-modes", .Tar, modes: .Exact))
print f"{p"plain-modes/setuid".metadata()?.mode % 4096} {p"exact-modes/setuid".metadata()?.mode % 4096}"
write_tar(p"many.tar", [{name: f"f{index}", kind: "0", link: "", data: b"x"} for index in range(6)])
show("max entries", archive.extract(p"many.tar", p"too-many", .Tar, max_entries: 3))
show("max entry", archive.extract(p"many.tar", p"too-big", .Tar, max_entry: 0))
show("max output", archive.extract(p"many.tar", p"too-much", .Tar, max_output: 1024))
show("enough", archive.extract(p"many.tar", p"enough", .Tar, max_entries: 6))
run sh -c "ls -a | sort"
