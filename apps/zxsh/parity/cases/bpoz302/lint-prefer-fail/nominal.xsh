error LoadError = Failed(message: Str)

proc load() -> Result[Int] {
  return Err(LoadError.Failed("no configuration"))
}

print load()?
