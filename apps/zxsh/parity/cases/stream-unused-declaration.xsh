stream first() [] -> Stream[Int] { yield 1 }
pure twice(n: Int) -> Int { n * 2 }
stream second() [] -> Stream[Int] { yield @[3, 4] }
proc main() [io] { print ${twice(21)} }
