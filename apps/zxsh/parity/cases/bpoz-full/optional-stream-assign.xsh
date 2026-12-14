# A null-seeded local can hold a process stream and be cleared again.
proc go() {
  var current = null
  current = run.stream --text --accept=[0] sh -c "echo first"
  current = null
  current = run.stream --text sh -c "echo second"
  current = null
  print ("cleared")
}
go()
