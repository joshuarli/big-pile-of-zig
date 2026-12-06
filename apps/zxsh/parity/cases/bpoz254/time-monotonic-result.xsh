proc wrong() [time] -> Int {
  time.monotonic()
}
print ${wrong()}
