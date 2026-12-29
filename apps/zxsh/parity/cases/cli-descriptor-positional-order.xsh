const schema = {source: {form: "SRC"}, dest: {form: "DST"}, jobs: {form: "--jobs N", default: 1}}
let first = cli.parse(["one", "two"], schema)?
let second = cli.parse_full(["one", "two"], schema)?
let third = cli.parse(args, {b: {positional: true}, a: {positional: true, default: args.get(0)}})?
print ${first.source} ${second.values.dest} ${third.a}
