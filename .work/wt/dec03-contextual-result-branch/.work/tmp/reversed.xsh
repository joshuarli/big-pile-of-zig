error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  if flag { 7 } else { Err(CombineError.Stop(2)) }
}
print ${combine(true)?}
print ${combine(false) ?? 99}

