stream rows() [] -> Stream[Int] { let zero = 0; yield 1 / zero }
proc main() { for item in rows() { print $item } }
