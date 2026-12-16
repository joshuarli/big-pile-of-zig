##! Error fallback reachable success fixture.
pure choose(outcome: Result[Int]) -> Int {
  let selected = outcome ?? { |_| return 7 }
  selected
}
