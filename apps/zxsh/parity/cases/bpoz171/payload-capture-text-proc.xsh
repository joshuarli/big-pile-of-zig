proc f() -> Int {
  let observed = try {
    let value = run.capture --text --accept=[0] cat < missing
    1
  }
  return observed?
}
print (f())
