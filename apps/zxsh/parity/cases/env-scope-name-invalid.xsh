proc enter(name: Str) [env, error] -> Result[Str] {
  env ({[name]: "x"}) { "inside" }?
}

for name in ["", "1A", "A-B", "A=B", "_ok9"] {
  match try { enter(name)? } {
    Ok(value) => print $value
    Err(error) => print $name $error.message
  }
}
let _ = enter("bad name")?
