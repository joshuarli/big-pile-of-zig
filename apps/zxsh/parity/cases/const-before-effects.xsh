# A later invalid constant rejects the script: neither the print nor the
# command runs.
print "must-not-run"
run touch marker
const bad = 1 / 0
