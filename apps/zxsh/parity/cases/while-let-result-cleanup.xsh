pure three() -> Result[Int] { Ok(3) }
proc main() [io] {
  var n = 0
  while let Ok(item) = three() {
    defer { print $n }
    n += 1
    if n < item { continue }
    break
  }
}
