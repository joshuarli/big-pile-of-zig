pure make() -> Result[List[Map[Int]], Str] { [{a: 1}, {b: 2}] }
print ${make()?[1].get("b")?}
