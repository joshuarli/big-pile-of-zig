let body = "if flag { null } else { 1 }"
let source = r"""pure joined(flag: Bool) -> Int? {
  let selected = """ + body + r"""
  selected
}
print ${joined(true) ?? 0} ${joined(false) ?? 0}
"""
print $source
