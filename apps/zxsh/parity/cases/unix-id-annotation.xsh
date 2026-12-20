pure user_number(identity: UnixId) -> Int { identity.uid }
pure group_number(entry: UnixGroupId) -> Int { entry.gid }
let identity = unix.id()?
assert user_number(identity) == identity.uid
for entry in identity.groups { assert group_number(entry) == entry.gid }
print ok
