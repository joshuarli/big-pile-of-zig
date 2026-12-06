error E = Bad(code: Int) | Other
proc f(n: Int) -> Result[Int, E] {
  if n < 0 { return Err(.Bad(code: n)) }
  Ok(n)
}
print ${f(-1) is Err(.Bad {..})} ${f(1) is Err(.Bad {..})} ${f(-1) is Err(.Other {..})}
