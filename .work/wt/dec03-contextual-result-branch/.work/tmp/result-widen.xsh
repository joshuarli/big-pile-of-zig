error CombineError = Stop(item: Int)
pure choose(failed: Result[Int, CombineError], flag: Bool) -> Result[Int] {
  if flag { failed } else { 7 }
}
let failed: Result[Int, CombineError] = Err(CombineError.Stop(2))
assert choose(failed, false)? == 7
assert (choose(failed, true) ?? 99) == 99
