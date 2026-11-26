for input in ["-9223372036854775808", "9223372036854775807", "-0.0", "1e2", "1.0000000000000000000001", "0.10000000000000000001"] {
  match json.decode(input) {
    Ok(value) => print f"{input}={json.encode(value)?}"
    else => print f"{input}=unexpected"
  }
}
for input in ["-9223372036854775809", "1e999", "18446744073709551616"] {
  match json.decode(input) {
    Err(CodecError.Overflow {..}) => print f"{input}=Overflow"
    else => print f"{input}=unexpected"
  }
}
