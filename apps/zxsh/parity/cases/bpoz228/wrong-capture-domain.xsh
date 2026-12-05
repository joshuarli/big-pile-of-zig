proc run_it() -> Result[Str, Str] {
  let output = run.text false
  Ok(output)
}
let _ = run_it()
