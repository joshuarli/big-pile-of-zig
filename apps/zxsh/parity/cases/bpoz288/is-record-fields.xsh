let value = {answer: 42, extra: "kept"}
assert value is {answer: 42, ..}
assert ! (value is {answer: 0, ..})
print "matched"
