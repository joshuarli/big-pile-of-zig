##! Foreign function.
pure answer() -> Int { 42 }
## Returns a handle inside a record.
export pure make(n: Int) -> Any {
  let handle: Pure = answer
  {data: [n], hidden: handle}
}
