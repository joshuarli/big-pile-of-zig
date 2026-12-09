let root = fs.tempdir()?.host_path()?
let abc = fp"{root}/abc"
abc.write("abc")
type Sum = {checksum: Int, size: Int}
type Line = {binary: Bool, hex: Str, path: Str}
proc file_digest(p: Path) [] -> Result[Digest] { return hash.sha256(p) }
proc named(p: Path) [] -> Result[Digest] { return hash.digest_file(p, "sm3") }
proc summed(p: Path) [] -> Result[Sum] { return hash.checksum(p, "crc") }
pure line(s: Str) -> Result[Line] { return hash.parse_check_line(s) }
let d1 = file_digest(abc)?
let d2 = named(abc)?
let s = summed(abc)?
let l = line("ab *x")?
print $d1.hex()
print $d2.hex()
print $s.checksum
print $l.path
