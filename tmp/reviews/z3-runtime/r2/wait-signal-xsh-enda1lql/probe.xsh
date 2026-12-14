on TERM [io, process] { print "hook"; exit 42 }
on INT [io, process] { print "interrupt"; exit 43 }
defer { print "cleanup" }
let h = spawn run /bin/sh -c "echo \$\$ > owned-group; trap 'exit 0' TERM INT; touch ready; sleep 1.5" ?
let _ = process.wait_timeout([h], 2s)?
print "continued"
