assert process.signal_action("PIPE")? == "default"
process.set_signal_action("SIGPIPE", "ignore")?
assert process.signal_action("PIPE")? == "ignore"
process.set_signal_action(signal: "PIPE", action: "default")?
assert process.signal_action("PIPE")? == "default"
assert process.signal_action("0") is Err(_)
assert process.set_signal_action("PIPE", "invalid") is Err(_)
assert process.set_signal_action("KILL", "ignore") is Err(_)
