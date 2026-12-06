let result = process.run(process.command_argv(p"/bin/sh", ["sh", "-c", "trap '' TERM; (until [ -e go ]; do sleep 0.01; done; touch survived) >/dev/null 2>&1 & touch ready; while :; do :; done"], timeout: 500ms))
p"go".write("")?
time.sleep(400ms)
print (result is Err(_)) (p"survived".exists()?)
