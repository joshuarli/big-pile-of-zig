error CombineError = Stop(item: Int)
error OtherError = Stop(item: Int)
let r: Result[Int, CombineError] = 7
