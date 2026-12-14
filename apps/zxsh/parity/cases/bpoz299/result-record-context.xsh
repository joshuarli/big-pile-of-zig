type Parsed = {value: Int, issue: Str?, warning: Str?}
proc parse(quoted: Bool) -> Result[Parsed] {
  if quoted {
    return {value: 4, issue: null, warning: "quoted"}
  }
  let parsed: Parsed = if quoted { {value: 3, issue: "bad", warning: null} } else { {value: 0, issue: null, warning: null} }
  return parsed
}
let first = parse(true)?
let second = parse(false)?
print (first.value) (first.warning ?? "")
print (second.value) (second.issue ?? "")
