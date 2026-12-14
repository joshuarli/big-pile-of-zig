type Signed = {result: Int, data: Bytes}
type Unsigned = {result: UInt, data: Bytes}

pure signed() -> Result[Signed, Str] {
  Ok({result: -1, data: b""})
}

pure unsigned() -> Unsigned {
  {result: 0, data: b""}
}

let outcome = signed()
let out = match outcome {
  Err(_) => {
    unsigned()
  }
  Ok(reply) => {
    {result: reply.result, data: reply.data}
  }
}
print $out.result
