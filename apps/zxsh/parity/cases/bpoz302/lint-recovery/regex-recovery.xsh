##! Regex compiles inside result recovery fixture.
let recovered = regex.compile("(") ?? regex.compile(".*")?
let matched = match regex.compile("(") {
  Ok(value) => value,
  Err(_) => regex.compile(".*")?,
}
match regex.compile("(") {
  Ok(value) => { print ${value.matches("x")} },
  Err(_) => { let fallback = regex.compile(".*")?; print ${fallback.matches("x")} },
}
print ${recovered.matches("x")} ${matched.matches("x")}
