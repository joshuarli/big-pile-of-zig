cli main(...unknown: List[Str]) with {name: "pm", help: "top help"} {
  if unknown.len() == 0 { print "top" } else { let value = unknown[0]; print $value }
}
cli main repo(...unknown: List[Str]) with {name: "pm repo", help: "repository help"} {
  if unknown.len() == 0 { print "repo" } else { let value = unknown[0]; print $value }
}
cli main repo build(name: Str, count: Int = 2) with {name: "pm repo build"} {
  print f"{name} {count}"
}
