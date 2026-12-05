use model as left
use model_copy as right
let failure: Result[Int, right.Trouble] = left.missing()
let reason = match failure { Err(right.Trouble.Missing {reason}) => reason; else => "unexpected" }
print $reason
