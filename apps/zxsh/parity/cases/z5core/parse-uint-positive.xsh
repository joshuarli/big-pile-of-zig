for text in ["42", " 42 ", "0", "+42", "-1", "0x2a", "nope", "", "99999999999999999999", "007"] {
  match text.parse_uint_positive() {
    Ok(n) => print "ok $n"
    Err(e) => print "err ${e.kind} ${e.message}"
  }
}
let node = "sda12"
print ${node.byte_slice(3).parse_uint_positive()?}
let index = "x0".byte_slice(1).parse_uint_positive()?
print $index
