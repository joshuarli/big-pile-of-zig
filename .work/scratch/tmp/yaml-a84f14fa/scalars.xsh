for input in ["- &a abc\n- !tag boo\n", "[&a, *a, !!str foo, !foo &t \"x\"]", "a: &foo\n  key: v\n", "x: &a |\n  abc\n", "a: abc   # hello\n\n", "k:\n", "---\n", "a: &a\n"] {
  print (json.encode(yaml.source(input)?)?)
}
