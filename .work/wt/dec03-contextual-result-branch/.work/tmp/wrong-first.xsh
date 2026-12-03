error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  if flag { "str" } else { Err(CombineError.Stop(2)) }
}
