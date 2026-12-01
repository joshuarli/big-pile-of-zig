error UpdateError = Failed(code: Int)
type Flags = {debug: Bool}
type Build = {jobs: Int, flags: Flags}
type Config = {build: Build, name: Str}
proc first() [io] -> Int { print "first"; return 8 }
proc failed() [io, error] -> Result[Bool, UpdateError] { print "failure"; return Err(UpdateError.Failed(7)) }
proc later() [io] -> Str { print "later"; return "changed" }
proc update(value: Config) [io, error] -> Result[Config, UpdateError] {
  return {...value, build.jobs: first(), build.flags.debug: failed()?, name: later()}
}
var published: Config = {build: {jobs: 2, flags: {debug: false}}, name: "original"}
match update(published) {
  Ok(value) => published = value
  Err(UpdateError.Failed {code}) => print f"caught={code}"
}
print f"{published.name},{published.build.jobs},{published.build.flags.debug}"
