var cur: Int? = 1
if cur != null {
  let _ = retry [] { let old = cur; cur = null; old }
}
