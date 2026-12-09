let plan = process.command_argv(p"/bin/sh", ["sh", "-c", "sleep 2; touch late"], p".", {}, b"", p"out", p"err", timeout: 200ms)
let first = within 4s {
  let child = process.run(plan)
  match child {
    Ok(_) => "finished"
    Err(e) => e.message
  }
}
print (first ?? "scope expired")
let second = within 50ms {
  let child = process.run(plan)
  print "continued"
  child is Err(_)
}
print (second is Err(_))
