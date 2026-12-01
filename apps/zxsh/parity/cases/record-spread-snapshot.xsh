type Build = {jobs: Int, debug: Bool}
type Config = {build: Build, name: Str}
proc changed(value: Config) [io] -> Config { print "spread"; return value }
proc label(value: Str) [io] -> Str { print ${value}; return value }
let base: Config = {build: {jobs: 2, debug: false}, name: "original"}
let update = {
  name: label("before"),
  ...changed(base),
  build: {...base.build, jobs: 8},
  name: label("after"),
}
print ${update.build.jobs} ${update.build.debug} ${update.name}
print ${base.build.jobs} ${base.name}
let overlay = {...base, ...{name: 42, added: true}, build: base.build}
print ${overlay.name} ${overlay.added}
proc inspect() [io] {
  var source = {value: 10, tag: "old"}
  let saved = {
    ...source,
    tag: if true { source = {value: 20, tag: "new"}; "updated" } else { "unreached" },
  }
  print ${saved.value} ${saved.tag} ${source.value} ${source.tag}
}
inspect()
