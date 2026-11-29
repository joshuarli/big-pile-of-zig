cli main(name: Str, verbose: Bool = false, ...items: List[Str]) {
  print $name $verbose
  for item in items { print $item }
}
