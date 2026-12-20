use shapes
type C = module { export pure takes(xs: List[Any]) -> Int }
match module.load(Path(args[0]))?.require(C) { Ok(_) => print "accepted"; Err(_) => print "refused" }
