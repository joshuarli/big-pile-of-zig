proc descriptor() [] -> Record { {count: {kind: "Nope"}} }
let outcome = cli.parse([], descriptor())
test.error_kind(outcome, "cli-parse")?
let applet = cli.applet(["-h", "x"], {h: {form: "-h", default: false}, rest: {form: "...X"}})?
print ${applet.h} ${applet.rest.len()}
let stored = cli.parse(["--help"], {verbose: "Bool"}, command: "stored")
print kept
let value = stored?
print unreachable
