run sh -c "echo 'echo ran > ran' > script; chmod +x script"
run ./script
print "unreachable"
