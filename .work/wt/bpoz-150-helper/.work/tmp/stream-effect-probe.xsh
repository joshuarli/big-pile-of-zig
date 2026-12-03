stream rows() [io] -> Stream[Int] { yield 1 }
proc main() [] { for item in rows() { let _ = item } }
