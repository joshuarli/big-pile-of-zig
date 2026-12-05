proc f() -> Int {
  let r = cli.parse(["--nope"], {verbose: "Bool"}, command: "span-tool")
  let _ = r?
  return 1
}
proc main() -> Int { f() }
