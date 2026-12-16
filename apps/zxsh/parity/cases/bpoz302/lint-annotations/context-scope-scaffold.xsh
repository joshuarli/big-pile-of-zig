##! Context-scope scaffold fixture.
proc example() [env, error] {
  var selected = ""
  env ({XSH_SCOPE: "inner"}) { selected = env.get("XSH_SCOPE")? }?
  print $selected
}
