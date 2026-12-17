error E = Bad(message: Str)
proc main() -> Result[Str, E] { Err(E.Bad(message: "boom")) }
