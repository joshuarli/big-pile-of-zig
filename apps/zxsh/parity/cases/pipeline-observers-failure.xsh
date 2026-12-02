var events = ""
error Refusal = Rejected(message: Str)
error Other = Rejected(message: Str)
stream input() {
  defer { events += "c" }
  events += "p"
  yield 1
  events += "u"
  yield 2
}
proc reject(value: Int) -> Result[Unit, Refusal] {
  events += "r"
  Err(Refusal.Rejected(message: f"rejected {value}"))
}
proc consume() -> Result[List[Int]] { input() |> tee(reject) }
let recovered = try { consume()? }
assert recovered is Err(Refusal.Rejected)
let wrong = recovered is Err(Other.Rejected)
assert !wrong
match recovered {
  Err(error) => assert error.message == "rejected 1"
  Ok(_) => assert false
}
assert events == "prc"
