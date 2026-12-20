let answer = f0()
pure f0() { f1() }
pure f1() { f2() }
pure f2() { f3() }
pure f3() { f4() }
pure f4() { f5() }
pure f5() { f6() }
pure f6() { f7() }
pure f7() { f8() }
pure f8() { f9() }
pure f9() { f10() }
pure f10() { 1 }
print $answer
