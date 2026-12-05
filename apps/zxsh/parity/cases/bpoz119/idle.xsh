run sh -c "(sleep 0.2; kill -TERM \$PPID) &"
while true {
}
print "unreachable"
