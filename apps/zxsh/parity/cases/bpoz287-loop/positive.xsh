proc complete(flag: Bool) -> Int {
  loop {
    if flag { return 1 }
    break
  }
  2
}
loop {
  guard false else { break }
}
loop {
  assert true
}
