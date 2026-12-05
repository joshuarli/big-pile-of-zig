proc read(flag: Bool) [error] -> Int {
  if ! flag { Err(error.failure("refused"))? }
  1
}
print ${read(true)}
read(false)
