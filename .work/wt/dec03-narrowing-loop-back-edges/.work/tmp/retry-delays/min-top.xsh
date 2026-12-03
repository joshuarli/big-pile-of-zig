var cur: Int? = 1
if cur != null {
  let r = retry [] { let old = cur + 1; cur = null; old }
  print (r ?? 0)
}
