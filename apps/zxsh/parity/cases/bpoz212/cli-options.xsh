cli main(max_items: Int = 3, run_n: Int = 1) with {parameters: {run_n: {form: "-n --run-n RUN"}}} { print f"{max_items}:{run_n}" }
