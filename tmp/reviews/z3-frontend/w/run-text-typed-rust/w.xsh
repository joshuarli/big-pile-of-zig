proc f() -> Result[Str, ProcessError] {
  let t = run.text echo hi?
  Ok(t)
}
print ${f()?}
