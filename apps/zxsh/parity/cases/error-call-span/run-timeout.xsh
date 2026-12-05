proc f() -> Int {
  run --timeout=100ms sleep 3
  return 1
}
print (f())
