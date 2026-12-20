enum Suite { Rust, Native }
error ShardError = Uncovered(suite: Suite, unit: Str)
pure uncovered(suite: Suite) -> Result[Int, ShardError] {
  Err(ShardError.Uncovered(suite:, unit: "smoke"))
}
match uncovered(Native) {
  Ok(_) => { assert false }
  Err(ShardError.Uncovered {suite, unit, ..}) => {
    assert suite == Native
    print $unit
  }
}
