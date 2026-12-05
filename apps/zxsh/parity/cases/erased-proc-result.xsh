proc plain(n: Int) -> Int { n + 1 }
proc wrapped(n: Int) -> Result[Int] { Ok(n + 2) }
proc select(wrap: Bool) -> Proc {
  return wrapped when wrap
  return plain
}
for wrap in [false, true] {
  let chosen = select(wrap)
  let value = chosen.call(10)?
  print ${value.require(Int)?}
}
