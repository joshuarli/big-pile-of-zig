##! Helper module.

pure used() -> Int {
  42
}

pure unused() -> Int {
  used()
}

## Answer.
export pure answer() -> Int {
  used()
}
