assert json.encode(toml.decode("")?)? == "{}"
print "empty {}"
let value = toml.decode("""title = "example"
ratio = 1.0
[[services]]
name = "worker"
port = 8080
[[services]]
name = "api"
port = 8081
""")?
print json.encode(value)?
let inline = toml.decode("table = {\n  x = 1, # TOML 1.1\n  nested = {\n    enabled = true,\n  },\n}\n")?
print json.encode(inline)?
let escaped = toml.decode("esc = \"a\\eb\\x41\"\nmultiline = \"\"\"one\ntwo\"\"\"\n")?
print json.encode(escaped)?
test.error_kind(toml.decode("a = 1\na = 2\n"), "CodecError.DuplicateKey")
print "duplicate DuplicateKey"
test.error_kind(toml.decode("a = 18446744073709551616\n"), "CodecError.Overflow")
print "integer Overflow"
test.error_kind(toml.decode("a = -9223372036854775809\n"), "CodecError.Overflow")
print "negative Overflow"
test.error_kind(toml.decode("a = 1e400\n"), "CodecError.Overflow")
print "exponent Overflow"
test.error_kind(toml.decode("a = inf\n"), "CodecError.Overflow")
print "inf Overflow"
test.error_kind(toml.decode("when = 2026-10-26T12:34:56.123456789Z\n"), "CodecError.UnsupportedValue")
print "offset datetime UnsupportedValue"
test.error_kind(toml.decode("when = 2026-10-26\n"), "CodecError.UnsupportedValue")
print "local date UnsupportedValue"
test.error_kind(toml.decode("when = 12:34:56\n"), "CodecError.UnsupportedValue")
print "local time UnsupportedValue"
