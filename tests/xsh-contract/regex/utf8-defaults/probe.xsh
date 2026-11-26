pure default_regex(pattern = rx"^é+$") -> Regex { pattern }
print f"utf8={default_regex().matches("éé")}"
let found = default_regex().find("éé")
print f"end={found[0].end}"
let dynamic = regex.compile("[0-9]+")?
print f"dynamic={dynamic.matches("42")}"
