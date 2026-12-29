let source = [1,2]
if let [head, ..tail] as original = source { var copied = original; copied += [3]; var rest = tail; rest += [4]; assert original == [1,2]; assert tail == [2]; assert source == [1,2]; assert copied == [1,2,3]; assert rest == [2,4]; assert head == 1 }
print "ok"
