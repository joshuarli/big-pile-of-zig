let exe = applet.current_exe()?
for method in ["io.stdin_bytes()", "io.stdin_read(1)"] {
  p"reader.xsh".write(f"""defer p"cleaned".write("done")?
p"ready".write("ready")?
let _ = {method}?
print "unreachable"
""")?
  let script = r"""
rm -f ready cleaned fifo
mkfifo fifo || exit 1
exec 3<>fifo
"$1" reader.xsh <fifo 3>&- &
child=$!
wait_marker() {
  i=0
  while [ ! -f "$1" ] && [ "$i" -lt 150 ]; do
    sleep 0.01
    i=$((i+1))
  done
  test -f "$1"
}
wait_marker ready || exit 2
sleep 0.05
kill -TERM "$child"
if wait_marker cleaned; then
  echo cleaned
else
  echo blocked
  kill -KILL "$child"
fi
exec 3>&-
wait "$child"
echo status:$?
rm -f fifo ready cleaned
"""
  run sh -c $script sh $exe
}
