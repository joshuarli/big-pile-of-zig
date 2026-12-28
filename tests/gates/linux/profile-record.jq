{profile: $name, execution: $execution, status: $status, detail: $detail}
+ (if $receipt_invocation != "" then {receipt_invocation: $receipt_invocation} else {} end)
