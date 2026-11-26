let value = {title: "example", enabled: true, nested: {ports: [80, 443]}, services: [{name: "api"}, {name: "worker"}]}
let encoded = toml.encode(value)?
p"effects/config.toml".write(encoded)
print "--- encoded"
print $encoded
let decoded = toml.decode(encoded)?
print json.encode(decoded)?
let original = p"effects/config.toml".read_text()?
test.error_kind(toml.write(p"effects/config.toml", {bad: null}), "CodecError.UnsupportedValue")
assert p"effects/config.toml".read_text()? == original
print "failed write left the file unchanged"
test.error_kind(toml.encode({bytes: b"text"}), "CodecError.UnsupportedValue")
print "bytes UnsupportedValue"
test.error_kind(toml.encode({values: [null]}), "CodecError.UnsupportedValue")
print "null element UnsupportedValue"
