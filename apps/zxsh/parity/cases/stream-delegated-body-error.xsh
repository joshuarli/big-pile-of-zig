error E = Missing(message: Str)
proc failure() [] -> Result[Unit, E] { return Err(E.Missing(message: "late failure")) }
stream child() [error] -> Stream[Int] { yield 1; failure()? }
stream parent() [error] -> Stream[Int] { yield @child() }
proc main() [io, error] {
  for item in parent() { print f"{item}" }
}
