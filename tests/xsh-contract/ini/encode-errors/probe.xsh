test.error_kind(ini.encode({"": "x"}), "CodecError.UnsupportedValue")
print "empty name UnsupportedValue"
test.error_kind(ini.encode({"a=b": "x"}), "CodecError.UnsupportedValue")
print "equals name UnsupportedValue"
test.error_kind(ini.encode({"a:b": "x"}), "CodecError.UnsupportedValue")
print "colon name UnsupportedValue"
test.error_kind(ini.encode({"[name": "x"}), "CodecError.UnsupportedValue")
print "bracket name UnsupportedValue"
test.error_kind(ini.encode({"a\nb": "x"}), "CodecError.UnsupportedValue")
print "line break name UnsupportedValue"
test.error_kind(ini.encode({a: 1}), "CodecError.UnsupportedValue")
print "integer value UnsupportedValue"
test.error_kind(ini.encode({a: true}), "CodecError.UnsupportedValue")
print "boolean value UnsupportedValue"
test.error_kind(ini.encode({a: null}), "CodecError.UnsupportedValue")
print "null value UnsupportedValue"
test.error_kind(ini.encode({a: [1]}), "CodecError.UnsupportedValue")
print "sequence UnsupportedValue"
test.error_kind(ini.encode({s: {a: 1}}), "CodecError.UnsupportedValue")
print "section integer UnsupportedValue"
test.error_kind(ini.encode({s: {a: b"bytes"}}), "CodecError.UnsupportedValue")
print "section bytes UnsupportedValue"
test.error_kind(ini.encode({s: {nested: {a: "value"}}}), "CodecError.UnsupportedValue")
print "nested section UnsupportedValue"
let accepted = {s: {"a[b": "1"}, "a]b": {name: "worker"}}
print json.encode(ini.decode(ini.encode(accepted)?)?)?
print f"accepted={json.encode(accepted)?}"
