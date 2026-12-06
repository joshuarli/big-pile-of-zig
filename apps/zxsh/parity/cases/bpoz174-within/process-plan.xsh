let plan = process.command_argv("sh", ["sh", "-c", "sleep 1; touch late"], p".", {}, b"", p"out", p"err")
var reached = false
let result = within 100ms {
  let outcome = process.run(plan)
  reached = true
  outcome is Ok(_)
}
time.sleep(1100ms)
print $reached
print (result is Err(_))
