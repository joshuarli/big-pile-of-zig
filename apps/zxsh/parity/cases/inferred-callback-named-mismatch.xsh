pure invoke(action, value) { action(payload: value) }
pure echo(message: Str) -> Str { message }
print invoke(echo, "sample")
