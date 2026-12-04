type P = proc(items: List[Int]) [time] -> Int
proc wrong(items: List[Int]) [env] -> Int { 1 }
let r: P = wrong
