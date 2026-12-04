let n = 0.0 / 0.0
let encoded = json.encode([n])
test.error_kind(encoded, "CodecError.UnsupportedValue")?
let dynamic: Any = b"bytes"
test.error_kind(json.encode(dynamic), "CodecError.UnsupportedValue")?
let _ = json.encode([n])?
