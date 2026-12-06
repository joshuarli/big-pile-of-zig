proc mark_collision(label: Str, value: archive.Collision) [io] -> archive.Collision {
  print $label
  return value
}
proc mark_level(label: Str, value: Int) [io] -> Int {
  print $label
  return value
}
p"root".mkdir()
p"root/member".write("payload")
let root = p"root"
let target = p"must-not-be-created.tar"
archive.create(
  target,
  root,
  [p"member"],
  .Tar,
  collision: mark_collision("collision", .Replace),
  level: mark_level("level", 99),
)?
