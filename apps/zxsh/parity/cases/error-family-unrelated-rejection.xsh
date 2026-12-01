error Expected = Missing(tool: Str)
error Actual = Failed(code: Int)

proc wrong() -> Result[Str, Expected] {
  Err(Actual.Failed(7))
}

wrong()
