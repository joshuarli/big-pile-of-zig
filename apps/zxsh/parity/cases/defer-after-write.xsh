var r: Int? = 3
if r != null {
  { defer { r = null } }
  let n: Int = r
  print $n
}
