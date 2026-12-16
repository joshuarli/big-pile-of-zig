##! Static regex literal refusal fixture.
let pattern = "[a-z]+"
let invalid = regex.compile("(")
let dynamic = regex.compile(pattern)?
let consumed = regex.compile("[a-z]+")
let recovered = regex.compile("[a-z]+") ?? rx".*"
let contextual = regex.compile("[a-z]+").context("user pattern")?
let unrepresentable = regex.compile("\"\"\"")?
let commented = regex.compile(
  # explanation
  "[a-z]+",
)?
print ${dynamic.matches("x")} ${recovered.matches("x")} ${contextual.matches("x")} ${unrepresentable.matches("x")} ${commented.matches("x")}
