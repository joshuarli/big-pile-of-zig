var reached = false
let outer = within 35ms {
  let inner = within 5s { time.sleep(2s)
    2
  }
  reached = true
  inner ?? 0
}
assert ! reached
assert outer is Err(_)
let finished = within 5s {
  let first = within 10ms { time.sleep(2s)
    3
  }
  first is Err(_)
}
print (finished == Ok(true))
