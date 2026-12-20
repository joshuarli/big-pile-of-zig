type Signed = {result: Int, data: Bytes}
type Unsigned = {result: UInt, data: Bytes}
let signed: Signed = {result: -1, data: b""}
let unsigned: Unsigned = {result: 0, data: b""}
let out = if false { unsigned } else { signed }
print $out.result
