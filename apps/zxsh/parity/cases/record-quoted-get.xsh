proc inspect() [io, error] {
  let original = {"build.jobs": 7, "release-name": "first"}
  let updated = {...original, "build.jobs": 8}
  let name = "build.jobs"
  assert updated.get(name)? == 8
  assert original.get(name)? == 7
  assert updated.get("release-name")? == "first"
  print "kept"
}
inspect()
