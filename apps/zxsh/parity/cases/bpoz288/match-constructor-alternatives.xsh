proc missing() [fs, error] -> Result[Str] {
  p"/definitely/missing/bpoz288".unlink()?
  Ok("")
}
proc failing() [error] -> Result[Str] {
  error.fail("plain")?
  Ok("")
}
proc classify(label: Str, r: Result[Str]) [io, error] {
  match r {
    Err(is NotFound) | Err(is Timeout) => print f"{label}: facet"
    Err(error) => print f"{label}: other {error.message}"
    Ok(_) => print f"{label}: ok"
  }
  match r {
    Ok(_) | Err(_) => { }
  }
  let word = match r {
    Ok(_) | Err(is NotFound) => "first",
    Err(_) => "second",
  }
  print f"{label}: {word}"
}
classify("missing", missing())
classify("failing", failing())
classify("ok", Ok("x"))
