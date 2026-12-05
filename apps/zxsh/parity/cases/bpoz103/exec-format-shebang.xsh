run sh -c "printf '#!/bin/sh\necho ran > ran\n' > script; chmod +x script"
run ./script
print "after"
