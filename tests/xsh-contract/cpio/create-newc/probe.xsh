# XSH creates newc archives; reading one back gives the original names and
# payload sizes.
let root = fs.tempdir()?.host_path()?
fp"{root}/a.txt".write("hello\n")
let packed = fp"{root}/pkg.cpio"
archive.create(packed, fp"{root}", [p"a.txt"], .Cpio)
print (fp"{packed}".read_bytes()?.slice(0, 6) == b"070701")
for entry in archive.list(packed, .Cpio)? {
  print f"{entry.path.display()}|{entry.size ?? -1}"
}
