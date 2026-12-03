var cur: Int? = 1
if cur != null {
  let r = retry [] { let old = cur; cur = null; old }
  print (r ?? 0)
}
