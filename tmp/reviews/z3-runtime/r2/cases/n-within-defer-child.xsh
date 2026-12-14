let r = within 100ms {
  defer { run /bin/sh -c "sleep 0.3; touch defer-done" }
  time.sleep(1s)
  1
}
print (r is Err(_)) (p"defer-done".exists()?)
