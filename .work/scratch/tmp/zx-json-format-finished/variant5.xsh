enum Suite { Rust, Native }
proc show(suite: Int) { assert suite == 1 }
proc choose(value: Result[Int]) -> Result[Int] {
  let n = value ?? { |failure|
    show(.Native)
    return Err(failure)
  }
  Ok(n)
}
if let Err(_) = choose("bad".parse_int()) { print recovered }
