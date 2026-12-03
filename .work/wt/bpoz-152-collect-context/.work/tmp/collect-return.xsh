pure make(flag: Bool) -> List[Int] {
  if flag { collect {} } else { collect { yield 2 } }
}
print ${make(true).len()}
