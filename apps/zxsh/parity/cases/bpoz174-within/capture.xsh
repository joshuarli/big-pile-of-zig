let result = within 300ms {
  let captured = run.bytes sh -c "trap 'touch terminated; exit 0' TERM; while :; do sleep 2; done"
  captured.len()
}
print (result is Err(_))
