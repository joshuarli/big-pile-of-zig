error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int] {
  if flag { Err("no") } else { 7 }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

