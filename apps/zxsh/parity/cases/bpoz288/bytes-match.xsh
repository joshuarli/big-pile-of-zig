pure k(s: Bytes) -> Str {
  match s {
    b"\x1b[A" => "up"
    b"\x1b[15~" | b"x" => "f5"
    else => "other"
  }
}
print (k(b"\x1b[A")) (k(b"x")) (k(b"\x1b[15~")) (k(b"zz")) (k(b""))
let s = b"ab"
match s {
  b"ab" => print "stmt ab"
  else => print "stmt else"
}
let v = match b"q" { b"q" => 1, else => 2 }
print $v
