proc work() {
  defer { exit 4 }
  return
}
work()
