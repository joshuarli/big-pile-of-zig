# A Regex method can't fail, so `?` after it keeps its value.
let pattern = regex.compile(r"^use ([a-z]+)( as [a-z]+)?$")?
let captured = pattern.captures("use git")?
print captured.len() "${captured[1]}"
let other = pattern.captures("let git = 1")?
print other.len()
print pattern.matches("use git")?
let found = pattern.find("use git")?
print found.len()
for group in pattern.captures("use git as g")? { print $group }
