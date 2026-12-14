use choices as c

pure value_block(outer: Bool, fallback: Str?, inner: Bool) -> Str? {
  let selected = if outer { fallback } else {
    { if inner { null } else { fallback } }
  }
  selected
}
pure nested_if(value: Str?, fallback: Str?, inner: Bool) -> Str? {
  let selected = if value != null { value } else {
    if inner { fallback } else { fallback }
  }
  selected
}
pure nested_statement_if(outer: Bool, fallback: Str?, inner: Bool) -> Str? {
  let selected = if outer { fallback } else {
    { if inner { null } else { "fallback" } }
  }
  selected
}
pure enum_candidate(flag: Bool) -> c.Choice {
  let selected = if flag { c.Ready } else { .Stopped }
  selected
}
pure nested_enum_candidate(outer: Bool, inner: Bool, fallback: c.Choice?) -> c.Choice? {
  let selected = if outer { fallback } else {
    if inner { null } else { .Stopped }
  }
  selected
}
pure empty_list_context(outer: Bool, inner: Bool, fallback: List[Int]?) -> List[Int]? {
  let selected = if outer { fallback } else {
    if inner { [] } else { fallback }
  }
  selected
}
print ${value_block(true, "present", false) ?? ""}
print (value_block(false, null, true) == null)
print (value_block(false, "fallback", false) == "fallback")
print ${nested_if("present", "fallback", true) ?? ""}
print ${nested_if(null, "fallback", false) ?? ""}
print ${nested_statement_if(true, "present", false) ?? ""}
print (nested_statement_if(false, null, true) == null)
print (nested_statement_if(false, null, false) == "fallback")
print (enum_candidate(true) == c.Ready)
print (enum_candidate(false) == c.Stopped)
print (nested_enum_candidate(true, false, c.Ready) == c.Ready)
print (nested_enum_candidate(false, true, null) == null)
print (nested_enum_candidate(false, false, null) == c.Stopped)
print ${empty_list_context(false, true, null)?.len() ?? -1}
print ${empty_list_context(true, false, null)?.len() ?? -1}
