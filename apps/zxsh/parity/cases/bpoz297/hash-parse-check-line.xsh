type Line = {binary: Bool, hex: Str, path: Str}
proc show(r: Result[Line]) {
  match r {
    Ok(v) => print f"ok hex={v.hex} path=[{v.path}] binary={v.binary}"
    Err(e) => print f"err {e.message}"
  }
}
let digest = "900150983cd24fb0d6963f7d28e17f72"
for line in [f"{digest}  docs/readme.txt", f"{digest} *readme.bin", f"{digest}  my file.txt ", f"{digest}  *readme.bin", f"{digest}  **readme.bin", "900150983CD24FB0D6963F7D28E17F72  readme.txt", "900150983CD24FB0D6963F7D28E17F72 *readme.bin\r", "ABC  x\r\r", "abc  readme.txt", f"{digest} *readme.bin  suffix", "", digest, "  readme.txt", f"{digest}  ", f"{digest} *", "  zz", "zz  ", "zz  readme.txt", "900150983cd24fb0d6963f7d28e17e7g  readme.txt", "a\tb  c", "é  x", "ab *", "ab  *", "ab **"] {
  show(hash.parse_check_line(line))
}
show(hash.parse_check_line(line: "ab  c"))
test.error_kind(hash.parse_check_line(""), "checksum-line")
