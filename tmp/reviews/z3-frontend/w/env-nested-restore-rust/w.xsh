env ({FOO: "1"}) { env ({FOO: "2"}) { print ${env.get("FOO")?} }
 print ${env.get("FOO")?} }
print ${env.get("FOO") ?? "unset"}
