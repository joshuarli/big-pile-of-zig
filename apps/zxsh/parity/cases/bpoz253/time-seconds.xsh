print time.seconds(3)
print time.seconds(-1)
print time.seconds(9223372036854775807)
print time.seconds(seconds: 2)
print ${time.seconds(2) == 2000ms}
print ${time.seconds(0) == 0ms}
