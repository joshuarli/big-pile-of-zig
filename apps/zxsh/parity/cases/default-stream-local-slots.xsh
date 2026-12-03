stream rows(item = { let x = 7; x }, extra: Int = 2) -> Stream[Int] { yield item + extra }
proc caller() [io] { let x = 40; for item in rows() { print $item }; print $x }
caller()
for item in rows(extra: 9, item: 1) { print $item }
