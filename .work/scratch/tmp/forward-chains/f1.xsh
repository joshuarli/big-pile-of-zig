let answer = f0()
pure f0() { f1() }
pure f1() { 1 }
print $answer
