error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { "str" }
}
