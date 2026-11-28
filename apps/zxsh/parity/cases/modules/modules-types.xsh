use shapes as s
pure describe(scene: s.Scene) -> Str {
  f"{scene.name}:{scene.size}"
}
let a = s.Scene(name: "x", size: 3)
let b = s.make("y")
print ${describe(a)} ${describe(b)}
