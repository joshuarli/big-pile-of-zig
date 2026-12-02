var closed = 0
stream empty() [] -> Stream[Int] {
    defer { closed += 1 }
    for i in range(0) { yield i }
}

match empty() |> min() {
  Err(error) => assert error.message == "stream was empty"
  Ok(_) => assert false
}
assert closed == 1

let text_failure: Result[Int, Str] = Err("details")
match text_failure {
  Ok(_) => assert false
  Err(text) => assert text == "details"
}

let present = [7] |> max()
match present {
  Err(_) => assert false
  Ok(value) => assert value == 7
}
