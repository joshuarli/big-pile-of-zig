proc pick(flag: Bool) -> Result[Int] { if flag { 1 } else { 2 } }
print ${pick(true)?} ${pick(false)?}
