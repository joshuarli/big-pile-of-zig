let outcome: Result[Unit] = within 300ms {
  run sh -c "sleep 1"
}
assert outcome is Err(_)
print "diagnostic-v2-deadline"
