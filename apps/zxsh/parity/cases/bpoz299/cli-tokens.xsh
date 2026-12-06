proc show(argv: List[Str], flags: List[Str]) {
  match cli.tokens(argv, flags) {
    Ok(tokens) => {
      for token in tokens { print (token.kind) "[" (token.name) "]" "[" (token.value) "]" }
      print "--"
    }
    Err(failure) => print "error" (failure.message)
  }
}
show(["-abc", "--long", "--key=v=w", "file", "-", "-5", "-x1", "--", "-a", "--b"], [])
show(["-ofile", "-o", "next", "-abo", "rest", "--output", "out", "--output=x", "tail"], ["o", "output"])
show(["--", "--"], [])
show(["--=v", "---x", "--=", "-é", "-ßoz"], ["o"])
show(["-o"], ["o"])
show(["-ao"], ["o"])
show(["--output"], ["output"])
show([], [])
show(["-1x", "-.5", "-x-"], [])
for token in cli.tokens(["-q", "a"])? { print (token.kind) (token.name) }
