error Stop = Bad(message: Str)
pure pause(n: Int) -> Int {
  var i = 0
  while i < n { i += 1 }
  i
}
proc choose() [error] -> Result[List[Int]] {
  [1, 2] |> par-map(jobs: 2) { |x|
    if x == 1 {
      defer { let ticks = pause(1000000) }
      return Err(Stop.Bad(message: "canceled first"))
    }
    let ticks = pause(20000)
    return Err(Stop.Bad(message: "winner"))
    x
  }
}
let result = choose()?
print $result.len()
