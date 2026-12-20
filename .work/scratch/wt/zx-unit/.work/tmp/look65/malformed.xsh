  for pattern in [
    r"(?<=a+)b",
    r"(?<!a|bc)d",
    r"\2(a)",
    r"(a\1)",
    r"(?P=n)(?P<n>x)",
  ] {
    test.error_kind(regex.compile(pattern), "regex-compile")
  }
