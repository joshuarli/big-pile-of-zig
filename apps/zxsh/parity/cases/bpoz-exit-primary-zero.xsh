proc work() {
  defer { exit 4 }
  exit 0
}
work()
