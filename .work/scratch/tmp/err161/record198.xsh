type Refusal = {status: Int, text: Str}
pure parse(ok: Bool) -> Result[Str, Refusal] {
  if ok { Ok("done") } else { Err(Refusal(2, "invalid")) }
}
pure describe(ok: Bool) -> Str {
  match parse(ok) {
    Ok(value) => value,
    Err(reason) => f"{reason.status}: {reason.text}",
  }
}
print describe(true)
print describe(false)
