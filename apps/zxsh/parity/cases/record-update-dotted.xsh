type Flags = {debug: Bool, optimize: Bool}
type Build = {jobs: Int, flags: Flags, tags: List[Str]}
type Config = {build: Build, name: Str}
proc traced(value: Config) [io] -> Config { print "base"; return value }
proc inspect() [io, error] {
  var source: Config = {build: {jobs: 2, flags: {debug: false, optimize: false}, tags: ["old"]}, name: "original"}
  let alias = source
  let updated: Config = {
    ...traced(source),
    build.jobs: if true { source = {...source, name: "changed", build: {...source.build, flags: {...source.build.flags, debug: true}}}; print "jobs"; 8 } else { 0 },
    build.flags.optimize: if true { print "optimize"; source.build.flags.debug } else { false },
    build.tags: [],
  }
  assert updated.build.tags.len() == 0
  print f"{updated.name},{updated.build.jobs},{updated.build.flags.debug},{updated.build.flags.optimize}"
  print f"{alias.name},{alias.build.flags.debug},{source.name},{source.build.flags.debug}"
}
inspect()
