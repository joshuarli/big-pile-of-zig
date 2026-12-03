error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
pure combine(flag: Bool) -> Result[Int, CombineError] {
  let failed: Result[Int, CombineError] = Err(CombineError.Stop(2)); if flag { failed } else { 7 }
}
print ${combine(false)?}
print ${combine(true) ?? 99}

