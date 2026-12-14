pure f(flag: Bool) -> Int {
  var found = null
  if flag { found = [1] }
  found?.len() ?? 0
}
print ${f(true)} ${f(false)}
