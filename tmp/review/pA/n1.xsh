pure f(flag: Bool) {
  var found = null
  if flag { found = "x" }
  found
}
print ${f(true) ?? "none"} ${f(false) ?? "none"}
