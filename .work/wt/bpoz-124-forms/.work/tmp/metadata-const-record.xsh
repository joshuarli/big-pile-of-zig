const CONFIG = {name: "run", parameters: {n: {form: "-n N"}}}
cli main(n: Int = 1) with CONFIG { print $n }
