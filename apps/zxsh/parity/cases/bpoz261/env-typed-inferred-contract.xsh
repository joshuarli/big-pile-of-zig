proc inferred() -> Path { env.Path.HOME ?? p"/" }
print (inferred())
