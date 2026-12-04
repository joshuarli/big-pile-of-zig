pure dynamic(value: Record) -> Record { value }
let parsed = cli.parse(["--jobs", "8", "--list", "1", "--list", "2"], dynamic({jobs: {kind: "Int"}, list: {kind: "List[Int]"}, wait: {default: "3s", kind: "Duration"}, root: {kind: "Path", default: "a/b"}}))?
print ${parsed.get("jobs")?.require(Int)?}
for item in parsed.get("list")?.require(List[Int])? { print $item }
print ${parsed.get("wait")?.require(Duration)?} ${parsed.get("root")?.require(Path)?}
const commands = {build: {form: "build ROOT ...REST", options: {jobs: {form: "-j --jobs N", kind: "UInt", default: 2}, verbose: "Bool"}}}
let command = cli.commands(["build", "--jobs", "-1", "x"], commands)
test.error_kind(command, "cli-parse")?
let ok = cli.commands(["build", "--jobs=3", "x", "y", "--verbose", "--", "-z"], commands)?
print ${ok.command} ${ok.action} ${ok.jobs} ${ok.verbose} ${ok.root} ${ok.rest.len()} ${ok.rest[1]}
let opts = cli.applet(["-n3", "-a", "-b", "-n", "4"], {n: {form: "-n N", kind: "Int"}, a: {form: "-a", default: false, conflicts: "b"}, b: {form: "-b", default: false, conflicts: "a"}})?
print ${opts.n ?? 0} ${opts.a} ${opts.b}
