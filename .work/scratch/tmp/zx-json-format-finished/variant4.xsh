enum Suite { Rust, Native }
proc show(suite: Suite) { assert suite == Native }
proc choose(value: Result[Int]) -> Result[Int] {
  let n = value ?? { |failure|
    show(.native)
    return Err(failure)
  }
  Ok(n)
}
if let Err(_) = choose("bad".parse_int()) { print recovered }
