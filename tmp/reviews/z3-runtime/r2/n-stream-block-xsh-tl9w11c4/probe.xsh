if true {
  let s = run.stream --text /bin/sh -c "printf 'a\\n'; sleep 0.3; touch reached" ?
}
time.sleep(500ms)
print (p"reached".exists()?)
