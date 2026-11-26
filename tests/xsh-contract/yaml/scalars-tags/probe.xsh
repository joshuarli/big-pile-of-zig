let value = yaml.decode("""name: worker
quoted: "8080"
port: 8080
ratio: 1.0
legacy: yes
empty: null
flags: [true, false]
date: 2026-10-26
data: !!binary AP9h
""")?
let name = json.get(value, ["name"])?.require(Str)?
let quoted = json.get(value, ["quoted"])?.require(Str)?
let port = json.get(value, ["port"])?.require(Int)?
let ratio = json.get(value, ["ratio"])?.require(Float)?
let legacy = json.get(value, ["legacy"])?.require(Str)?
let flags = json.encode(json.get(value, ["flags"])?)?
let date = json.get(value, ["date"])?.require(Str)?
let data = json.get(value, ["data"])?.require(Bytes)?.base64()
print f"name={name}"
print f"quoted={quoted}"
print f"port={port}"
print f"ratio={ratio}"
print f"legacy={legacy}"
assert json.get(value, ["empty"])? == null
print "empty null"
print f"flags={flags}"
print f"date={date}"
print f"data={data}"
let explicit = yaml.decode("""%YAML 1.2
---
flag: !!bool true
text: !!str 42
""")?
let flag = json.get(explicit, ["flag"])?.require(Bool)?
let text = json.get(explicit, ["text"])?.require(Str)?
print f"flag={flag}"
print f"text={text}"
assert yaml.decode("")? == null
print "empty document null"
test.error_kind(yaml.decode("%YAML 1.1\n---\nflag: yes\n"), "CodecError.Syntax")
print "version Syntax"
test.error_kind(yaml.decode("9223372036854775808"), "CodecError.Overflow")
print "integer Overflow"
test.error_kind(yaml.decode("!custom value"), "CodecError.UnsupportedValue")
print "custom tag UnsupportedValue"
test.error_kind(yaml.decode("value: !custom [1]"), "CodecError.UnsupportedValue")
print "nested tag UnsupportedValue"
test.error_kind(yaml.decode("!!timestamp 2026-10-26"), "CodecError.UnsupportedValue")
print "timestamp UnsupportedValue"
test.error_kind(yaml.decode("1: value"), "CodecError.UnsupportedValue")
print "integer key UnsupportedValue"
test.error_kind(yaml.decode("? [a, b]\n: value\n"), "CodecError.UnsupportedValue")
print "collection key UnsupportedValue"
