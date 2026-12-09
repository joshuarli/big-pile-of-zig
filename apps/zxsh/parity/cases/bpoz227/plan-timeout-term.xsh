let result = process.run(process.command_argv(p"/bin/sh", ["sh", "-c", "trap 'touch term; exit 0' TERM; touch ready; while :; do :; done"], timeout: 300ms))
print (result is Err(_)) (p"ready".exists()?) (p"term".exists()?)
