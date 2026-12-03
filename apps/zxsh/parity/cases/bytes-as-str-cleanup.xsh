proc decode(value: Bytes) -> Result[Str] {
  defer { print "cleanup" }
  value as Str
}
let success = decode(b"ok")
let failure = decode(b"\xff")
match success { Ok(value) => print $value; Err(_) => print "wrong" }
match failure { Ok(_) => print "wrong"; Err(error) => print $error.message }
