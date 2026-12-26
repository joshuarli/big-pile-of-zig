# `?` under a declared type asks for a Result, also after a Regex method.
let groups: List[Str] = rx"(a)".captures("a")?
print groups.len()
