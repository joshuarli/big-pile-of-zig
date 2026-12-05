let result = within 100ms {
  defer { time.sleep(250ms)
    print "cleanup"
  }
  7
}
print (result == Ok(7))
