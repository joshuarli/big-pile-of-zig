let sent = run.capture --text sh -c "echo out;echo err >&2" >&2
print ("out=" + sent.stdout + "err=" + sent.stderr)
