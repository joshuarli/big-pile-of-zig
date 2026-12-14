# Origin: archive.list through an outer decoder in Rust XSH 2c92eebef
# (crates/xsh-archive/src/archive.rs): a gzip tarball lists its members, and a
# damaged checksum surfaces once the listing reads to the end of the stream.
fp"src/dir".mkdir()
fp"src/dir/a.txt".write("payload payload payload\n")
run sh -c "cd src && touch -t 200001010000 dir dir/a.txt && COPYFILE_DISABLE=1 tar --format ustar -cf ../pkg.tar dir && gzip -n -c ../pkg.tar > ../pkg.tgz && COPYFILE_DISABLE=1 tar --format ustar -cjf ../pkg.tbz dir"
for entry in archive.list(p"pkg.tgz", .Tar)? {
  print (entry.path.display())
}
print (archive.list(p"pkg.tbz", .Tar)?.collect().len())
let packed = p"pkg.tgz".read_bytes()?
p"crc.tgz".write(bytes.concat([packed[..packed.len() - 8], b"\x00\x00\x00\x00", packed[packed.len() - 4..]]))
for entry in archive.list(p"crc.tgz", .Tar)? {
  print f"listed {entry.path.display()}"
}
