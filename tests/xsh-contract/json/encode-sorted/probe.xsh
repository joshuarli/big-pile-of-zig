let value = {z: 1, a: 2}
let compact = json.encode(value)?
let pretty = json.encode(value, pretty: true)?
p"effects/encoded.json".write(f"{compact}\n{pretty}\n{json.encode_lines([value, value])?}")
print $compact
