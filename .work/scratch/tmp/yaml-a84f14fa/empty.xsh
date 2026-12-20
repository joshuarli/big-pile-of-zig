for input in ["[&x   , *x]", "a: &a\nb: 2\n", "a: &a  # note\n", "a: &a  ", "a: &a\n\n# test\nb: x\n", "a: &a\n  # test\n", "- &a\n- *a\n", "a: &a"] {
  print (json.encode(yaml.source(input)?)?)
}
