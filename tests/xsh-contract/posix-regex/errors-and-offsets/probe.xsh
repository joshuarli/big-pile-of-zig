match test.error_kind(regex.captures_bytes("[", b""), "regex-match") {
  Ok(_) => print "badpattern=regex-match"
  Err(_) => print "badpattern=unexpected"
}
match test.error_kind(regex.captures_bytes("a", b"ab", offset: -1), "regex-match") {
  Ok(_) => print "negative=regex-match"
  Err(_) => print "negative=unexpected"
}
match test.error_kind(regex.captures_bytes("a", b"ab", offset: 3), "regex-match") {
  Ok(_) => print "outside=regex-match"
  Err(_) => print "outside=unexpected"
}
match test.error_kind(regex.captures_bytes(r"\bdev0\b", b"dev0", extended: true), "regex-match") {
  Ok(_) => print "wordboundary=regex-match"
  Err(_) => print "wordboundary=unexpected"
}
let empty = regex.captures_bytes("$", b"ab", offset: 2)?
let e0 = empty[0] ?? {start: -1, end: -1}
print f"dollar={e0.start}-{e0.end}"
