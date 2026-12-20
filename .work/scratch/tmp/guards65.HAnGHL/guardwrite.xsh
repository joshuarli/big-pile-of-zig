proc write_to_missing() [fs,error] {
  guard let _ = p"absent/a".write_atomic("text") else { |problem| fail f"oops: {problem.message}" }
  print "ok"
}
write_to_missing()?
