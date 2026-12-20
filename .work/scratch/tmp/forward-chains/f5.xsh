let answer = f0()
pure f0() { f1() }
pure f1() { f2() }
pure f2() { f3() }
pure f3() { f4() }
pure f4() { f5() }
pure f5() { 1 }
print $answer
