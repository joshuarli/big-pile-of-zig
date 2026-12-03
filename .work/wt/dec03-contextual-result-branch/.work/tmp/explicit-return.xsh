error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  return if flag { Err(CombineError.Stop(2)) } else { 7 }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

