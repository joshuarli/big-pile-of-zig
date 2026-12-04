let before = env.get("PATH")?
let snapshot = env.PATH
env.PATH.prepend("/zxsh-first")?
env.PATH.append(path: p"/zxsh-last")?
assert snapshot != env.PATH
assert env.get("PATH")? == f"/zxsh-first:{before}:/zxsh-last"
assert env.PATH.pop()? == p"/zxsh-last"
assert env.get("PATH")? == f"/zxsh-first:{before}"
let dollar = "$"
run /bin/sh -c f"echo {dollar}PATH"
