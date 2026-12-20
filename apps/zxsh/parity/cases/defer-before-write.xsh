var r: Int? = 3
if r != null {
  let n: Int = { defer { r = null }; r }
  print $n
}
