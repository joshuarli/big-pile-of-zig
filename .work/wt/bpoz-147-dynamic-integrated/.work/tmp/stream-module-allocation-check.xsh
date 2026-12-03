type Labeler = module { export pure label(value: Str = "contract") -> Str }
stream rows() [] -> Stream[Int] { yield 1; yield 2 }
let child = module.load(Path(args[0]))?.require(Labeler)?
for item in rows() { print ${child.label(f"{item}")} }
