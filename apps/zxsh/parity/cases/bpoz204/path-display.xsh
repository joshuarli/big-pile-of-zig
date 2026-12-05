let name = b" \xffbad\xe2\x82 " as Path
print (name.display().trim())
assert name.bytes() == b" \xffbad\xe2\x82 "
