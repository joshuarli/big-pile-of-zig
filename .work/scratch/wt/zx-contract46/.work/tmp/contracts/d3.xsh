use shapes
type C = module { export pure apply(f: pure(x: Int) -> Int) -> Int }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
