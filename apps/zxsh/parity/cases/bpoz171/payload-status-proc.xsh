proc f() -> Int {
  let observed = try {
    let value = run.status --accept=[0] cat < missing
    1
  }
  return observed?
}
print (f())
