let result = within 250ms {
  let rows = run.stream --text sh -c "trap 'touch term; exit 7' TERM; sleep 1; touch late; echo x" ?
  var count = 0
  for row in rows { count += 1 }
  count
}
print (result is Err(_))
