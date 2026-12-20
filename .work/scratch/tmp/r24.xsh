error F = Busy | Gone
let r = retry [] on (
  F.Busy {..} |
  F.Gone {..}
) { 5 }
print (r ?? 0)
