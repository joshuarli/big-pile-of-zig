pure f(x: Int?) -> Int {
  var cur = x
  if cur != null {
    let r = retry [] { let old = cur + 1; cur = null; old }
    return r ?? 0
  }
  0
}
print (f(3))
