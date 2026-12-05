error BlockError = Failed(message: Str)
pure failed() -> Result[Unit, BlockError] { Err(BlockError.Failed("cleanup failure")) }
proc expose() {
  let condition = false
  let outcome = try {
    { defer failed()?; assert condition }
    "value"
  }
  print ${outcome ?? {|failure| failure.message}}
}
expose()
