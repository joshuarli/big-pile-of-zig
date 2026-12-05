if true {
  let rows = run.stream --text /bin/sh -c r"echo $$ > pid; touch stream-ready; exec sleep 30" ?
  while !p"stream-ready".exists() { time.sleep(5ms) }
  let child = spawn run /bin/sh -c r"trap 'if kill -0 $(cat pid) 2>/dev/null; then echo live; else echo stopped; fi; exit 0' TERM; touch child-ready; while :; do :; done" ?
  while !p"child-ready".exists() { time.sleep(5ms) }
}
run /bin/rm pid
