pure rows() -> List[Int] { collect { yield @[]; yield 3 } }
print ${rows().len()}
