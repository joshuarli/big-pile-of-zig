proc pick() [time, error] -> Result[Int] {
  var rounds = 0
  for limit in [50ms, 3s] {
    rounds += 1
    let value = within limit {
      if rounds == 1 { continue }
      time.sleep(100ms)
      return 42
    }
    print "unexpected"
  }
  0
}
let answer = pick()?
print $answer
