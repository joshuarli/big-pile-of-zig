let r = env ({FOO: "1"}) { env.get("FOO")? }
print ${r?}
