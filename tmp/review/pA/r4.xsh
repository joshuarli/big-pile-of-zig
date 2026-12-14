error E = Missing(code: Int)
pure bad() -> Result[Map[Int], E] { Err(.Missing(code: 7)) }
pure use() -> Result[Int, E] {
  let xs = [entry.value for entry in bad()]
  Ok(xs.len())
}
print ${use().is_err()}
