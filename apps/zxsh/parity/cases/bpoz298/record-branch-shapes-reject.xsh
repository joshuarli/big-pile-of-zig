proc main() {
  let x: Record = if true { {A: 1} } else { "no" }
  let _ = x
}
