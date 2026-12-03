stream rows() [] -> Stream[Int] { yield 1; yield later }
for item in rows() { print $item; break }
let later = 2
