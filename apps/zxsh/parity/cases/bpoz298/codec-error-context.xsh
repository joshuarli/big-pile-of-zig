if let Err(CodecError.Encoding {..}) = error.fail("ordinary") {
  print "unexpected codec payload"
} else {
  print "ordinary error"
}
let root = fs.tempdir()?.host_path()?
let input = fp"{root}/sample.csv"
input.write(b"a\n\xff\n")
if let Err(CodecError.Encoding {format, input_path, offset, ..}) = csv.read(input) {
  assert format == "csv"
  assert input_path == input
  assert offset == 2
  print "csv encoding context"
} else {
  assert false
}
if let Err(CodecError.Options {input_path, ..}) = csv.read(input, delimiter: "\n") {
  assert input_path == input
  print "csv options context"
} else {
  assert false
}
if let Err(CodecError.Encoding {format, input_path, offset, ..}) = codec.read("csv", input) {
  assert format == "csv"
  assert input_path == input
  assert offset == 2
  print "codec file encoding context"
} else {
  assert false
}
if let Err(.Encoding {format, input_path, offset, ..}) = codec.decode_bytes("toml", b"a=\xff") {
  assert format == "toml"
  assert input_path == null
  assert offset == 2
  print "codec bytes encoding context"
} else {
  assert false
}
match toml.declared_keys("[outer]\na = 1", ["outer", "a", "b"]) {
  Err(.Schema {value_path, ..}) => { print f"toml key path {value_path ?? "-"}" }
  else => assert false
}
let from_file = csv.read(input)
if let Err(CodecError.Encoding {offset, ..}) = from_file {
  print f"stored {offset == 2}"
}
