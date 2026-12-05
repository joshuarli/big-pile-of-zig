proc f() -> Int {
  let r = cli.commands(["nope"], {build: {positionals: ["root"]}})
  let _ = r?
  return 1
}
print (f())
