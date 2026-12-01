cli main(...items: List[Str]) with {parameters: {items: {form: "...FILE"}}} {
  for item in items { print $item }
}
