error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
let r: Result[Int, CombineError] = if true { Err(CombineError.Stop(2)) } else { 7 }
