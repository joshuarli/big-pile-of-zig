let result = within 250ms {
  let rows = run.stream --text sh -c "exec 1>&-; trap 'touch term; exit 7' TERM; sleep 1; touch late" ?
  for row in rows { print $row }
  1
}
print (result is Err(_))
