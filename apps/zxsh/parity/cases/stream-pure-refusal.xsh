var stage = 0
stream rows() [] -> Stream[Int] { stage = 1; yield 2 }
pure read() -> Int { for n in rows() { return n }; 0 }
print read()
print $stage
