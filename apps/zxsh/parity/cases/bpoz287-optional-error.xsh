error Problem = Failed : InvalidData
let failure: Error? = Problem.Failed("42")
assert failure?.message == "42"
