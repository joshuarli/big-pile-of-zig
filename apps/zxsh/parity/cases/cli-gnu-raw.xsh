# Origin: core/lib/gnu.xsh prepare_arguments and src/modules/cli/gnu.rs at 2c92eebef
let parsed = cli.applet(["-a\0gnu-raw-argument-2-ff80\0"], {gnu: {prog: "demo"}, all: {form: "-a", default: false}})?
print ${parsed.all}
