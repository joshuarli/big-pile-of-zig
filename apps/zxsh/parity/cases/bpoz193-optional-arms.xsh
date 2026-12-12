pure choose(flag: Bool) -> Int? { if flag { 42 } else { null } }
pure match_value(flag: Bool) -> Str? {
  let value: Str? = match flag { true => "yes", false => null }
  value
}
print ${choose(true) ?? 0} ${choose(false) ?? 0}
print ${match_value(true) ?? "none"} ${match_value(false) ?? "none"}
