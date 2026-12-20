type Unsigned = {result: UInt, data: Bytes}
pure unsigned() -> Unsigned {
  {result: 0, data: b""}
}
let x: Unsigned = unsigned()
