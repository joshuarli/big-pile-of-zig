proc go() {
  run ./script
  print "unreachable"
}
run sh -c "echo 'echo ran > ran' > script; chmod +x script"
go()
