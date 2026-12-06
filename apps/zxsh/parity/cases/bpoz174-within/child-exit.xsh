let result = within 5s {
  run sh -c "exit 17"
  4
}
print (result is Err(_))
