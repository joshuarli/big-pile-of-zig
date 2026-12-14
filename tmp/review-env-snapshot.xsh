let snapshot = env.PATH
env.PATH.append("/first")?
snapshot.append("/second")?
print env.get("PATH")?
