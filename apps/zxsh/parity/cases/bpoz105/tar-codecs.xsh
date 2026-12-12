# Origin: archive.extract through outer decoders in Rust XSH 2c92eebef
# (crates/xsh-archive/src/archive.rs, tests/xsh/stdlib/archive.xsh): gzip,
# bzip2 and xz tarballs by content and by name, a damaged checksum, a cut
# stream, and a decoder the input does not match.
proc show(label: Str, outcome: Result[Unit, ArchiveError]) [io] {
  match outcome {
    Ok(_) => print f"{label}: ok"
    Err(failure) => print f"{label}: {failure.message}"
  }
}
p"src/dir".mkdir()
p"src/dir/a.txt".write("payload payload payload\n")
run sh -c "cd src && touch -t 200001010000 dir dir/a.txt && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar dir && gzip -n -c ../pkg.tar > ../pkg.tgz && COPYFILE_DISABLE=1 tar --format ustar -cjf ../pkg.tar.bz2 dir && COPYFILE_DISABLE=1 tar --format ustar -cJf ../pkg.tar.xz dir"
show("gzip", archive.extract(p"pkg.tgz", p"gz", .Tar))
show("bzip2", archive.extract(p"pkg.tar.bz2", p"bz2", .Tar))
show("xz", archive.extract(p"pkg.tar.xz", p"xz", .Tar))
show("named gzip", archive.extract(p"pkg.tgz", p"named", .Tar, compression: .Gzip))
show("plain as gzip", archive.extract(p"pkg.tar", p"wrong", .Tar, compression: .Gzip))
show("gzip as plain", archive.extract(p"pkg.tgz", p"plain", .Tar, compression: .Plain))
print (p"gz/dir/a.txt".read_text()?)
print (p"bz2/dir/a.txt".read_text()?)
print (p"xz/dir/a.txt".read_text()?)
let packed = p"pkg.tgz".read_bytes()?
p"cut.tgz".write(packed[..packed.len() - 6])
show("cut", archive.extract(p"cut.tgz", p"cut", .Tar))
p"crc.tgz".write(bytes.concat([packed[..packed.len() - 8], b"\x00\x00\x00\x00", packed[packed.len() - 4..]]))
show("crc", archive.extract(p"crc.tgz", p"crc", .Tar))
let packed_xz = p"pkg.tar.xz".read_bytes()?
p"cut.txz".write(packed_xz[..packed_xz.len() - 3])
show("cut xz", archive.extract(p"cut.txz", p"cutxz", .Tar))
run sh -c "ls -a | sort"
