pure z_unused() -> Int {
  return 1
}

pure shadowed() -> Int {
  return 2
}

on INT [] {
  let callback = shadowed
}

let shadowed = 3
pure a_unused() -> Int {
  return 4
}
