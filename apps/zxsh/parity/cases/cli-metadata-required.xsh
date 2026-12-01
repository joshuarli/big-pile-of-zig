cli main(roots: List[Str]) with {parameters: {roots: {form: "--root PACKAGE"}}} {
  for root in roots { print $root }
}
