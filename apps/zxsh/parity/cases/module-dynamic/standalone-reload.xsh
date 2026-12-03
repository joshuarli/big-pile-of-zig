type Plugin = module { export pure label(value: Str = "contract") -> Str }
p"plugin.xsh".write("##! An old version.\n## Label.\nexport pure label(value: Str = \"old\") -> Str { value }\n")
let load_before = module.load(p"plugin.xsh")
p"plugin.xsh".write("##! A new version.\n## Label.\nexport pure label(value: Str = \"new\") -> Str { value }\n")
let load_after = module.load(p"plugin.xsh")
let old_module = load_before?
let old_check = old_module.require(Plugin)
let new_module = load_after?
let new_check = new_module.require(Plugin)
let old = old_check?
let new = new_check?
print ${old.label()} ${new.label()}
