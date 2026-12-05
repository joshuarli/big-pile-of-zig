proc cleanup() [] { print "cleanup" }
stream numbers() [error] -> Stream[Int] { defer cleanup(); print "pull:1"; yield 1; print "pull:2"; yield 2 }
proc add(item: Int, amount: Int = 10) [] -> Int { print "call"; return item + amount }
proc main() [error] {
  for value in (numbers() |> map(add)) {
    print $value
    break
  }
}
