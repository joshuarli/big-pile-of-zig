let s = run.stream --text sh -c "printf 'line\\n'; sleep 0.35; touch reached" ?
for line in s {
  print $line
  break
}
time.sleep(500ms)
print (p"reached".exists()?)
