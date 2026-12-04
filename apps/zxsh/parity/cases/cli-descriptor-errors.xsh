const schema = {count: {kind: "UInt", default: 1}, name: {kind: "Str", env: "NAME", required: false}, wait: {kind: "Duration", default: "2s", positive: true}}
for argv in [["--count", "-1"], ["--count", "2", "--count", "3"], ["--wait", "0s"], ["--nope"], ["-x"], ["extra"], ["--count"], ["--help"], ["-h"], ["--", "x"]] {
  match cli.parse(argv, schema, command: "tool") {
    Ok(value) => print ok ${value.count}
    Err(error) => print ${error.message}
  }
}
let found = cli.parse_full([], schema, {NAME: "env-name"})?
print ${found.values.name ?? "none"} ${found.sources.get("name")?.require(Str)?}
const commands = {build: {positionals: ["root", "n"], types: {n: "Int"}, min_rest: 1, rest: "more", aliases: ["b-it"]}}
for argv in [[], ["nope"], ["build"], ["build", "r", "x"], ["build", "r", "1"], ["b-it", "r", "1", "a"]] {
  let outcome = cli.commands(argv, commands)
  test.error_kind(outcome, "cli-commands")
}
