proc work() {
  defer { assert false, "cleanup" }
  exit 3
}
work()
