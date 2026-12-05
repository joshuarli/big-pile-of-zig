let parsed = Path.parse_bytes(b"dir/\xffname")?
print (parsed.bytes().len())
print (parsed.basename().byte_len())
let plain = Path.parse_bytes(bytes.from_text("a/b.txt"))?
print (plain.display())
match Path.parse_bytes(b"") {
  Ok(empty) => print (f"empty [{empty.display()}]")
  Err(e) => print (f"empty: {e.message}")
}
match Path.parse_bytes(b"a\x00b") {
  Ok(_) => print ("nul")
  Err(e) => print (f"nul: {e.message}")
}
