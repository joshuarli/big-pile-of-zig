let rows = run.stream --text sh -c "sleep 0.3; touch marker"
run sleep 1
print "dropped"
