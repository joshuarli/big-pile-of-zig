defer { print "cleanup" }
let captured = run.text /bin/sh -c "echo \$\$ > owned-group; trap '' TERM; touch ready; sleep 3; touch survived" 
print $captured
