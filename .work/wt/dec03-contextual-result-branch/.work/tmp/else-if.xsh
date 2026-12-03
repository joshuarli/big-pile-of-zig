error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  if flag { Err(CombineError.Stop(2)) } else if 3 == 1 { 6 } else { 7 }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

