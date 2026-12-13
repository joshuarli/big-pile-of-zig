proc main(...argv: List[Str]) -> Result[Unit] {
  let exports: Record = {sources: {name: "demo"}}
  let sources = match exports.get("sources") {
    Ok(value) => value.require(Record)?
    Err(error) => Err(error)?
  }
  print ${sources.keys().len()}
  return Ok()
}
