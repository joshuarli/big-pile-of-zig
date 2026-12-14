proc f() -> Int {
  env ({FOO: "1"}) { return 3 }
  4
}
print ${f()}
print ${env.get("FOO") ?? "unset"}
