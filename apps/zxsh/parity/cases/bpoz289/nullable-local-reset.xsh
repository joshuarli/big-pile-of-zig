# A `var` that starts as null takes its item type from a later store and
# from the nullable parameter it is passed to; storing null again resets it.
pure apply(name: Str, value: Str?) -> Str {
  name + (value ?? "-")
}

pure parse(spec: Str) -> Str {
  var out = ""
  var name = ""
  var value = null
  let n = spec.byte_len()
  for at in range(n + 1) {
    let ch = if at < n { spec.byte_slice(at, 1) } else { "" }
    if ch == ":" or ch == "" {
      out += apply(name, value)
      name = ""
      value = null
    } else if ch == "=" {
      value = ""
    } else if value == null {
      name += ch
    } else if ch != ";" {
      value = value + ch
    }
  }
  out
}

print (parse("a=1:b:c=23"))
