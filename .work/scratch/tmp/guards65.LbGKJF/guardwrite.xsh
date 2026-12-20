guard let _ = p"absent/a".write_atomic("text") else { |problem| fail f"oops: {problem.message}" }
print "ok"
