proc read(raw: Record) -> Result[Str] {
  let text: Str = if let Ok(value) = raw.get("name") { value.require()? } else { "unknown" }
  text
}
assert read({name: "ordinary"})? == "ordinary"
assert read({})? == "unknown"
assert read({name: 7}) is Err(_)
