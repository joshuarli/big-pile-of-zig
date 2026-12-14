pure f(flag: Bool) {
  let x = []
  if flag { return x }
  [1]
}
print ${f(true).len()}
