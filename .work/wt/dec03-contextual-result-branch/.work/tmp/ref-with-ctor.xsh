error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  let good: Result[Int, CombineError] = Ok(7); if flag { Err(CombineError.Stop(2)) } else { good }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

