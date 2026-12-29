let a = (Err(error.failure("x"))) ?? { |problem| problem.message }
print $a
