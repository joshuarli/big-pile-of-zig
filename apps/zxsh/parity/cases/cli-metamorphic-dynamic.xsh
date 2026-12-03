proc words() [io] -> List[Str] { print "arguments"; ["--title", "changed", "--verbose", "--jobs=9"] }
proc parse() [io, error] -> Str {
  let options = cli.parse(words(), {jobs: {kind: "Int", default: 4}, title: {kind: "Str", default: "initial"}, verbose: "Bool"})?
  assert options.jobs == 9
  assert options.verbose == true
  options.title
}
let title = parse()
print $title
