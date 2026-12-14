pure f(flag: Bool) {
  var found = null
  if flag { found = "s" }
  found?.display()
}
print ${f(true) ?? "none"}
