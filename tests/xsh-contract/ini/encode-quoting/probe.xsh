let config = {Empty: "", leading: " space", comment: "x ; y", quote: "\"quoted\"", path: "back\\slash", section: {message: "hello\nworld", blanks: "x\n\ny"}}
let encoded = ini.encode(config)?
print $encoded
print json.encode(ini.decode(encoded)?)?
print json.encode(ini.decode("[s]\nmessage = hello\n    world\n")?)?
test.error_kind(ini.encode({trailing: "x\n"}), "CodecError.UnsupportedValue")
print "trailing line break UnsupportedValue"
