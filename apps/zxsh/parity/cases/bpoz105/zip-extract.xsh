# Origin: archive.extract of ZIP archives in Rust XSH 2c92eebef
# (crates/xsh-archive/src/zip_reader.rs, tests/xsh/stdlib/archive.xsh): stored
# and deflated members, collision and replacement, a damaged CRC, a file that
# is not a zip, an escaping name and an outer compression.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"zsrc/many".mkdir()
p"zsrc/nested".mkdir()
for index in range(12) {
  fp"zsrc/many/file-{index}.txt".write(f"payload-{index}\n")
}
p"zsrc/nested/note.txt".write("deflated payload\ndeflated payload\ndeflated payload\n")
# zip stores each member's mtime, and its default extra fields add atime and
# owner ids; pinning the mtimes and passing -X keeps the archive bytes the same
# in the Rust and zxsh runs.
run sh -c "find zsrc -exec touch -t 202001010000.00 {} + && cd zsrc && /usr/bin/zip -q -X -0 -r ../stored.zip many && /usr/bin/zip -q -X -r ../deflated.zip nested && /usr/bin/zip -q -X ../escape.zip ../zsrc/nested/note.txt"
show("stored", archive.extract(p"stored.zip", p"out", .Zip))
show("deflated", archive.extract(p"deflated.zip", p"out", .Zip))
print (p"out/nested/note.txt".read_text()?)
print (p"out/many/file-7.txt".read_text()?)
p"out/many/file-0.txt".write("old\n")
show("collision", archive.extract(p"stored.zip", p"out", .Zip))
print (p"out/many/file-0.txt".read_text()?)
show("replace", archive.extract(p"stored.zip", p"out", .Zip, collision: .Replace))
print (p"out/many/file-0.txt".read_text()?)
show("escape", archive.extract(p"escape.zip", p"escape", .Zip))
show("gzip zip", archive.extract(p"stored.zip", p"gz", .Zip, compression: .Gzip))
p"not.zip".write("not a zip")
show("not zip", archive.extract(p"not.zip", p"not", .Zip))
let data = p"deflated.zip".read_bytes()?
var central = data.len() - 4
while data[central..central + 4] != b"PK\x01\x02" {
  central -= 1
}
let crc_byte = data.byte_at(central + 16) ?? 0
let flipped = if crc_byte % 2 == 0 { crc_byte + 1 } else { crc_byte - 1 }
p"crc.zip".write(bytes.concat([data[..central + 16], bytes.from_ints([flipped])?, data[central + 17..]]))
show("crc", archive.extract(p"crc.zip", p"crc", .Zip))
show("bytes", archive.extract(p"deflated.zip".read_bytes()?, p"from-bytes", .Zip))
run sh -c "find . -name '.xsh-archive-*' -print; ls -a | sort"
