type Signed = {result: Int, data: Bytes}
type Unsigned = {result: UInt, data: Bytes}
let signed: Signed = {result: -1, data: b""}
let unsigned: Unsigned = {result: 0, data: b""}
let out = match false {
  true => unsigned
  false => signed
}
print $out.result
