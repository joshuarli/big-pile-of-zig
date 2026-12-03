error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
let r: Result[Int] = if true { Err("no") } else { 7 }
