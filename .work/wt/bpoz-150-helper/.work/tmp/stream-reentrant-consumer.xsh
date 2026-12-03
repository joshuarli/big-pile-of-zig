stream rows() [io] -> Stream[Int] { defer { print "closed" }; yield 1; yield 2; yield 3 }
proc main() [io] {
  let source = rows()
  for outer in source {
    print f"outer {outer}"
    for inner in source { print f"inner {inner}"; break }
  }
}
