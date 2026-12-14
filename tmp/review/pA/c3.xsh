pure make(flag: Bool) -> Map[Int] {
  if flag { {a: 1} } else { {b: 2} }
}
print ${make(true).get("a")?}
