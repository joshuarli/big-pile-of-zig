proc pick(flag: Bool) [] -> Result[Int] {
  if flag { return Ok(8) } else { Ok(9) }
}
print ${pick(true)?} ${pick(false)?}
