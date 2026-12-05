let result = within 300ms {
  run sh -c "trap 'echo term; exit 23' TERM; while :; do sleep 2; done"
  4
}
print (result is Err(_))
