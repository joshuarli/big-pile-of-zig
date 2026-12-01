proc work() [io] {
  defer { let result: Result[Int] = try { assert false, "caught"; 3 }; print ${result ?? 7} }
}
work()
