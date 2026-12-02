proc report(value: Str) [io] -> Result[Str] {
  print f"callback:{value}"
  Ok(value)
}
proc decline(value: Str) [error] -> Result[Str] { fail value }
pure plain(value: Str) -> Str { value }
proc descend(callback, remaining) {
  if remaining == 0 { callback("complete") } else { ascend(callback, remaining - 1) }
}
proc ascend(callback, remaining) {
  if remaining == 0 { callback("complete") } else { descend(callback, remaining - 1) }
}
assert descend(report, 3)? == "complete"
assert ascend(plain, 2)? == "complete"
let recovered = descend(decline, 2) ?? "handled"
print $recovered
