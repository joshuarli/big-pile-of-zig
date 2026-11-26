# The header's checksum field is 1 while the payload's byte sum differs.
let dest = fp"{fs.tempdir()?.host_path()?}/out"
var outcome = "accepted"
match archive.extract(p"inputs/bad-crc.cpio", dest, .Cpio) {
  Ok(_) => outcome = "accepted"
  Err(.Corrupt {..}) => outcome = "corrupt"
  Err(_) => outcome = "other-error"
}
print $outcome
print fp"{dest}/a.txt".exists()?
