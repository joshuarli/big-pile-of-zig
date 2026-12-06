let ok = process.command_argv("true", ["true"])
let bad = process.command_argv("sh", ["sh", "-c", "exit 3"])
let sig = process.command_argv("sh", ["sh", "-c", "kill -TERM $$"])
for plan in [ok, bad, sig] {
  match process.run(plan) {
    Ok(status) => {
      if status.kind == "exec" { print ("exec") }
      print (status.kind)
      print (status.success)
      print (status.ok)
    }
    Err(e) => print (e.message)
  }
}
