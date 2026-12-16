##! Legacy env-scope migration fixture.
env {
  X = "one" # selected once
  Y = 2;
} { print ${env.get("X")?} }?
