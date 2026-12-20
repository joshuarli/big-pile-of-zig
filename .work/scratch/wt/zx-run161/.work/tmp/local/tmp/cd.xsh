let before = run.text pwd ?
cd (p"tests") {
 let xs = ["x"]
 let bad = xs[1]
} ?
