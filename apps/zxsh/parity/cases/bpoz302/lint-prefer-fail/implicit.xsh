error LoadError = Failed(message: Str)

proc load() -> Result[Int] {
  return Err(LoadError.Failed(message: "no configuration"))
}

print load()?
