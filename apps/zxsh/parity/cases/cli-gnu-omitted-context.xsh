# Origin: src/modules/cli/gnu.rs and runtime/eval/modules.rs test_temp_path at 2c92eebef
const schema = {
  gnu: {},
  file: {form: "--file", kind: "Path", default: "."},
  core_dir: {form: "--core", kind: "Path", default: "."},
  name: {form: "--name", default: "x", stop: true},
  xsh_bin: {form: "--bin", kind: "Path", default: "."},
  temp_root: {form: "ROOT", kind: "Path"},
}
let context = cli.parse(["--name=early"], schema)?
print ${test.temp_path(context)}
