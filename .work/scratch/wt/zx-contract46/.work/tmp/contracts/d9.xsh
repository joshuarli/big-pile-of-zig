type C = module { export pure take(s: Any) -> Str }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
