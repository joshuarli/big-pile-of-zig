use shapes
type C = module { export pure show(s: Str) -> Str }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
