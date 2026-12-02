error Failure = Lost(message: Str)
proc settle(outcome) {
  match outcome {
    Ok(_) => {}
    Err(failure) => { print f"failed: {failure}" }
  }
}
let issue: Result[Int] = Err(Failure.Lost("lost"))
settle(issue)?
