var cur: Int? = 1
if cur != null {
  let r = retry [] { let _ = cur + 1; cur = null }
}
