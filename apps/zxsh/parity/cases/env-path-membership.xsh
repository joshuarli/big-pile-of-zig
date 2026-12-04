let original = env.PATH
env.PATH.prepend("/zxsh-member")?
let updated = env.PATH
assert p"/zxsh-member" in updated
assert "/zxsh-member" in updated
assert p"/zxsh-member" not in original
assert p"/zxsh" not in updated
assert p"/zxsh-member/child" not in updated
print "membership ok"
