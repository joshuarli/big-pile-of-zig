proc owner(raw: Str, group_only = false) [error] -> Result[Str, Error] {
  if raw == "legacy" {
    if let Ok(parsed) = owner("modern") { return parsed }
  }
  if group_only { "group" } else { raw }
}
print ${owner("legacy", true)?} ${owner("modern", true)?}
