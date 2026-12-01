proc inspect() [error] {
  let original = {"build.jobs": 7}
  let missing = original.get("absent")?
}
inspect()
