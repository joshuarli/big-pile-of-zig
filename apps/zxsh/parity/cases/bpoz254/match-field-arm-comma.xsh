type R = {exit_code: Int}
proc f(n: Int) -> Result[R, Error] {
  Ok({exit_code: n})
}
proc g(n: Int) -> Int {
  match f(n) {
    Ok(result) => result.exit_code,
    Err(_) => -1,
  }
}
print ${g(4)}
proc h(n: Int) -> Int {
  match f(n) {
    Ok(result) => result.exit_code
    Err(_) => -1
  }
}
print ${h(5)}
