error E = Bad(code: Int, why: Str) | Other
proc f(n: Int) -> Result[Int, E] {
  if n < 0 { return Err(.Bad(code: n, why: "x")) }
  Ok(n)
}
print ${f(-1) is Err(.Bad {code, why})}
print ${f(-1) is Err(.Bad {code: c, ..})}
print ${f(-1) is Err(E.Bad {why, ..})}
