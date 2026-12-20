type M = module { export pure f(x: Str) -> Result[Record, Error] }
let m = module.load(p"x.xsh")?.require(M)?
