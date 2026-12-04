let _ = cli.parse([], {verbose: "Bool"})?
proc run_it() [error, io] {
  defer { print cleanup }
  let value = cli.parse(["--bad"], {verbose: "Bool"}, command: "tool")?
  print unreachable
}
run_it()?
