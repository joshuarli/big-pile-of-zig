let result = within 500ms {
  let _ = process.run(process.command_argv(p"/bin/sh", ["sh", "-c", "trap '' TERM; (until [ -e go ]; do sleep 0.01; done; touch survived) >/dev/null 2>&1 & trap 'exit 0' TERM; touch ready; while :; do :; done"]))?
  1
}
p"go".write("")?
var waited = 0
while !p"survived".exists()? and waited < 40 {
  time.sleep(25ms)
  waited += 1
}
print (result is Err(_)) (p"survived".exists()?)
