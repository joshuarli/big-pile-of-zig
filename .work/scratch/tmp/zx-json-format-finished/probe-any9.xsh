var value: Any = []
value = {required_status_checks: {contexts: ["CI"], checks: []}}
assert json.encode(value)? == "{\"required_status_checks\":{\"checks\":[],\"contexts\":[\"CI\"]}}"
