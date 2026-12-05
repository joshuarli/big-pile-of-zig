defer { print "first" }
errdefer { print "on error" }
defer { print "last" }
print "body"
exit 7
defer { print "never registered" }
print "never"
