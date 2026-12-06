pure bad() -> Int {
  let _ = user.current()?
  return 0
}
print "${bad()}"
