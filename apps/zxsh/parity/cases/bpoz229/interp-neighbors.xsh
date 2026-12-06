let value = 7
let raw = r"a ${value}"
let escaped = "a \${value}"
let raw_block = r"""
  a ${value}
  """
let formatted = f"a {value}"
print $raw
print $escaped
print $raw_block
print $formatted
print "a ${value}"
print "a ${"quoted"}"
