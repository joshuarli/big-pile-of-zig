let text = """%YAML 1.2
---
text: 'quoted value'
--- |
  block one
  block two
---
number: 7
"""
let items = codec.decode_all("yaml", text)? |> collect()
print f"count {items.len()}"
for item in items {
  match item {
    Ok(value) => print f"ok {json.encode(value)?}"
    else => print "other"
  }
}
