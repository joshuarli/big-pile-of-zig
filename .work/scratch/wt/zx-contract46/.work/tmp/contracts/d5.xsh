use shapes
type C = module { export pure rec(r: shapes.RA) -> Int }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
