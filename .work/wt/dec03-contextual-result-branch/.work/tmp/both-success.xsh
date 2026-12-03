error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  if flag { 11 } else { 7 }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

