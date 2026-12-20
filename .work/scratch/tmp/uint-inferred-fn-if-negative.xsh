type Signed = {result: Int, data: Bytes}
type Unsigned = {result: UInt, data: Bytes}
pure signed() -> Signed { {result: -1, data: b""} }
pure unsigned() -> Unsigned { {result: 0, data: b""} }
pure choose(flag) { if flag { unsigned() } else { signed() } }
let out = choose(false)
print $out.result
