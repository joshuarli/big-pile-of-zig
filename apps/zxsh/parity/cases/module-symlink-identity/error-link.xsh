use model as left
use model_link as right
let failure: Result[Int, right.Trouble] = left.missing()
let reason = match failure { Err(right.Trouble.Missing {reason}) => reason; else => "unexpected" }
print $reason
