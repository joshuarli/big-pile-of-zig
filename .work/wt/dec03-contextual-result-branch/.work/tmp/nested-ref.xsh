error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Result[Int, CombineError], CombineError] {
  let good: Result[Int, CombineError] = Ok(7); if flag { Err(CombineError.Stop(2)) } else { good }
}
let outer = combine(false)?
print ${outer?}
