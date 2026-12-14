let result = within 60ms {
  defer {
    time.sleep(150ms)
    print "cleanup reached"
  }
  print "body"
  1
}
print (result is Err(_))
