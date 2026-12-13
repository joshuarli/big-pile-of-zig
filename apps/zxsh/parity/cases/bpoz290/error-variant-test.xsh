error FetchError = Busy(message: Str) | Fatal(message: Str)
proc attempt(busy: Bool) -> Result[Str, FetchError] {
  if busy { return Err(FetchError.Busy("busy")) }
  Err(FetchError.Fatal("fatal"))
}
let result = attempt(true)
if let Err(reason) = result {
  print ${reason is FetchError.Busy} ${reason is FetchError.Fatal}
}
