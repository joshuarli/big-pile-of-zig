type Unsigned = {result: UInt, data: Bytes}
pure unsigned(x: Int) -> Unsigned {
  {result: x, data: b""}
}
print $unsigned(-1).result
