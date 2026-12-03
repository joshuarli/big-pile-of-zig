error CombineError = Stop(item: Int)
enum Mode { Deferred, Immediate }
pure choose(flag: Bool) -> Result[Mode, CombineError] {
  if flag { Err(CombineError.Stop(2)) } else { .Immediate }
}
assert choose(false)? == .Immediate
