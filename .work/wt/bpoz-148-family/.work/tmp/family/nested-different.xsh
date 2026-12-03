use nested.model as left
use nested.other as right
let _: Result[Int, right.Trouble] = left.missing()
