stream rows(n: UInt = -1) -> Stream[UInt] { yield n }
for n in rows() { print $n }
