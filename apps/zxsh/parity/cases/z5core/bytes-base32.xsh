for text in ["", "f", "fo", "foo", "foob", "fooba", "foobar"] {
  print "[${bytes.from_text(text).base32()}]"
}
print "${b"\xff\x00\x10".base32()}"
