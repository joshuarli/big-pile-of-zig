pure accepts(r: Regex, text: Str) -> Bool { r.matches(text) }
let pattern: Regex = rx"^[^a-z]+$"
print ${accepts(pattern, "é9")}
print ${accepts(pattern, "éa")}
print ${rx"^[α-ω]+$".matches("αβ")}
print ${rx"^[α-ω]+$".matches("αA")}
