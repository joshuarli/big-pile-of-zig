run sh -c "echo 'echo ran > ran' > script; chmod +x script"
let out = run.bytes ./script
print "unreachable ${out.len()}"
