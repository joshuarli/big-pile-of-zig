env ({ZV: "scope"}) {
  run ZV=overlay /bin/sh -c "printf '%s\\n' \"\$ZV\""
  run /bin/sh -c "printf '%s\\n' \"\$ZV\""
}
run /bin/sh -c "printf '[%s]\\n' \"\$ZV\""
