test.error_kind(codec.encode_all("toml", [1]), "CodecError.UnsupportedFormat")
test.error_kind(codec.encode_all("ini", [1]), "CodecError.UnsupportedFormat")
print (json.encode(codec.encode_all("yaml", [1, 2, 3])?)?)
print (json.encode(codec.encode_all("yaml", [])?)?)
print (json.encode(codec.encode_all("yaml", [{a: 1}, {a: 2}])?)?)
print (json.encode(codec.encode_all("yaml", [[1, 2], [3]])?)?)
match codec.encode_all_bytes("yaml", [1, 2]) {
  Ok(v) => { assert v == b"1\n...\n---\n2\n...\n"; print "bytes match" }
  Err(e) => print $e.message
}
