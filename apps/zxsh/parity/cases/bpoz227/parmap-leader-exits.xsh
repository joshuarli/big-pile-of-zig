# The stage waits for its command, not for a process that left the command's
# group. What is left in the group ends with it since #171, as in newer XSH.
proc work() [process, fs, time, error] -> Result[Int] {
  [1, 2] |> par-map(jobs: 2) { |n|
    if n == 2 {
      run /bin/sh -c "until [ -e ready ]; do sleep 0.01; done"
      fail "stopped"
    }
    run /bin/sh -c "trap 'exit 0' TERM; python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' sh -c 'touch ready; until [ -e go ]; do sleep 0.01; done; touch survived' >/dev/null 2>&1 & while :; do :; done"
    n
  } |> count()
}
let result = work()
p"go".write("")?
var waited = 0
while !p"survived".exists()? and waited < 40 {
  time.sleep(25ms)
  waited += 1
}
print (result is Err(_)) (p"survived".exists()?)
