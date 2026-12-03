use defaults
pure wrapper(value) { {value, number: defaults.shared(left: 9)} }
let answer = wrapper("ready")
print $answer.value $answer.number
print ${defaults.shared(right: 8)} ${defaults.shared()}
let combine = defaults.shared
print ${combine(right: 7)}
type Api = module { export pure shared(left: Int, right: Int) -> Int }
let api: Api = defaults
print ${api.shared(1, 3)}
print $defaults.ordinary
proc render() [io] -> Int { defaults.shown(value: 7) }
print ${render()}
