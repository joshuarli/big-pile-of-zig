type A = module { export pure f(value: Str) -> Str }
let r: Result[Int] = try { let m = module.load(p"x.xsh")?.require(A)?; 1 }
print "${r is Err(_)}"
