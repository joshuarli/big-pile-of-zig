error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Result[Int, CombineError], CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { Ok(Ok(7)) }
}
let outer = combine(false)?
print ${outer?}
