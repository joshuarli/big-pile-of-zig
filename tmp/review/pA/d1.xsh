pure make() -> Map[Int] { {a: 1, a: 2} }
print ${make().get("a")?}
