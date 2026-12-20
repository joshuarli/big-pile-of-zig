type C = module { export pure take(s: Str) -> Int }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
