errdefer { print "errdefer" }
defer { print "defer" }
print "body"
error.fail("script failed")?
errdefer { print "never registered" }
