error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
let r = if true { Err(CombineError.Stop(2)) } else { 7 }
