proc fail_value() [error] -> Result[Int] { fail "stop" }

proc gather() [io, error] -> Result[List[Int]] {
  let items: List[Int] = collect {
    yield 1
    yield fail_value()?
    print "unexpected"
  }
  Ok(items)
}

let result = gather()?
print "unexpected" ${result.len()}
