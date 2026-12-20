type Found = {kind: Str}
type Evidence = {kind: Str?}
pure pick_evidence(found: Result[Found, Str]) -> Result[Evidence?] {
  Ok(if let Ok(evidence) = found { evidence } else { null })
}
assert pick_evidence(Ok({kind: "yes"}))? == {kind: "yes"}
assert pick_evidence(Err("no"))? == null
