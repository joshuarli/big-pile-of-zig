proc apply(callback) {
  let output = callback("test")?
  output
}
proc echo(text: Str) -> Result[Str] { text }
proc entry() { apply(echo) }
let output = entry()?
assert output == "test"
print $output
