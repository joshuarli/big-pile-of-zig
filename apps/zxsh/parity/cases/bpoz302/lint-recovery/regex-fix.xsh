##! Static regex literal fixture.
let escaped = regex.compile("^\\s*[A-Z]+$")? # retained
let quoted = regex.compile("^\".*\"$")?
let raw = regex.compile(r"\$\{literal\}")?
print ${escaped.matches("WORD")} ${quoted.matches("\"word\"")} ${raw.matches(r"${literal}")}
