var cur: Int? = 1
if cur != null {
  let r = retry [] { cur = null; 1 }
  print (r ?? 0)
}
