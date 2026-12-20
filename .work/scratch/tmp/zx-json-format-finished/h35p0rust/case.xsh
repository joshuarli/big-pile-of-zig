assert toml.decode("not toml [") is Err(_)
