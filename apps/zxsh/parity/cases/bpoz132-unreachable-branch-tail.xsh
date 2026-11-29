pure branch(flag: Bool) {
  if flag { return 7; "unreachable" } else { 9 }
}
assert branch(true) == 7
assert branch(false) == 9
