let value = {name: "yes", nested: {items: [1, 2], flag: true}, empty: [], data: b"\0\xffa"}
let encoded = yaml.encode(value)?
p"effects/config.yaml".write(encoded)
print $encoded
let decoded = yaml.decode(encoded)?
let name = json.get(decoded, ["name"])?.require(Str)?
let items = json.get(decoded, ["nested", "items"])?
let flag = json.get(decoded, ["nested", "flag"])?.require(Bool)?
let empty = json.get(decoded, ["empty"])?
let data = json.get(decoded, ["data"])?.require(Bytes)?.base64()
print f"name={name}"
print f"items={json.encode(items)?}"
print f"flag={flag}"
print f"empty={json.encode(empty)?}"
print f"data={data}"
test.error_kind(yaml.encode(p"data"), "CodecError.UnsupportedValue")
print "unsupported path UnsupportedValue"
