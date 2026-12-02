proc settle(outcome) {
  match outcome {
    Ok(_) => {}
    Err(failure) => { print f"failed: {failure}" }
  }
}
settle(4)?
