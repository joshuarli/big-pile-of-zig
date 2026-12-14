pure f(flag: Bool) {
  var found = null
  if flag { found = p"a/b" }
  found?.display()
}
print ${f(true) ?? "none"}
