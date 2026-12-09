let value = run.capture --bytes sh -c "trap 'printf forwarded > marker; exit 7' TERM; sleep 1 & kill -TERM \$PPID; wait"
print "unreachable"
