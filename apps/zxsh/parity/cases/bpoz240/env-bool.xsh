for name in ["XSH_BPOZ240_UNSET", "XSH_BPOZ240_ON", "XSH_BPOZ240_ONE", "XSH_BPOZ240_NO", "XSH_BPOZ240_EMPTY", "XSH_BPOZ240_YES"] {
  print f"{name}: {env.bool(name)?} {env.bool(name, true)?}"
}
if env.bool("XSH_BPOZ240_ON") {
  print "on is true"
}
match env.bool("A=B") {
  Ok(value) => print f"unexpected {value}"
  Err(failure) => print f"name: {failure.message}"
}
match env.bool(name: "XSH_BPOZ240_YES", fallback: false) {
  Ok(value) => print f"named {value}"
  Err(failure) => print f"named: {failure.message}"
}
if env.bool("") {
  print "unreachable"
}
