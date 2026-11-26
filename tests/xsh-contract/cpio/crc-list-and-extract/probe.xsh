# CRC-newc payloads are checked while they are read; the fixture's checksums
# are correct, so listing and extraction both succeed.
let source = p"inputs/gnu-crc.cpio"
for entry in archive.list(source, .Cpio)? {
  print f"{entry.path.display()}|{entry.size ?? -1}"
}
let dest = fp"{fs.tempdir()?.host_path()?}/out"
archive.extract(source, dest, .Cpio)
print hash.sha256(fp"{dest}/dir/data.bin")?.hex()
print fp"{dest}/sym".readlink()?.display()
