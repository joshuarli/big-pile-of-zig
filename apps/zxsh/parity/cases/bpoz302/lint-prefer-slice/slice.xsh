let data = b"abcdef"
let prefix = data.slice(0, length: 3) # é retained
let suffix = b"abcdef".slice(offset: 2)
let whole = data.slice(0, data.len())
let empty = data.slice(0, 0)
let named = data.slice(length: 2, offset: 3)
let saturated = data.slice(offset: 1, length: 9223372036854775807)
let marker = b"#".slice(0, 1)
print ${prefix.base64()} ${suffix.base64()} ${whole.base64()} ${empty.base64()} ${named.base64()} ${saturated.base64()}
print ${marker.base64()}
