pure target() -> Int {
  return 1
}

pure unreachable_owner() -> Int {
  let callback = target
  return 2
}
