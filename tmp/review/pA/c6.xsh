pure make() -> Map[Path, Int] { {a: 1} }
print ${make().get(p"a")?}
