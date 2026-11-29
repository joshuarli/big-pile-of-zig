proc main(name: Str = "guest", ...argv: List[Str]) {
  print $name
  for item in argv { print $item }
}
