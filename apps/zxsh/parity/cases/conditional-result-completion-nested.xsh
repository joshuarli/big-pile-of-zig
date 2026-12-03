error CombineError = Stop(item: Int)
pure nested(bad: Bool, inner: Result[Int, CombineError]) -> Result[Result[Int, CombineError], CombineError] {
  if bad { Err(CombineError.Stop(2)) } else { inner }
}
