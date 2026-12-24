"""Plants wrong rules in `lifecycle.py`, one at a time, and looks for the scripts that notice.

    python3 -I scripts/zxsh_endings/plant.py              which wrong rules does `small.txt` miss?
    python3 -I scripts/zxsh_endings/plant.py --choose     writes a new `small.txt`

A wrong rule is the model with a condition always or never true, a part of a condition or an item of a list left out,
`and` and `or` exchanged, or an assignment left out. A script notices it if the wrong model, reading the script, expects
another status or other words.
"""

import argparse
import ast
import copy
import multiprocessing
import os
from pathlib import Path
import random
import signal
import sys
import time
import types

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE))

import sets  # noqa: E402
from explore import complete  # noqa: E402
from lifecycle import Machine, unfinished  # noqa: E402

MODEL = (HERE / "lifecycle.py").read_text()
# What writes the script and what only compares states isn't a rule.
NO_RULES = {"__init__", "key", "out", "tight", "recorded", "step", "write", "source", "render", "nested", "spelled_out",
            "unfinished", "by_table", "with_functions"}


def variants(node):
    """Yields a word for each way to get this piece of the model wrong, while the piece is that way."""
    if isinstance(node, ast.BoolOp):
        values, op = node.values, node.op
        for value in values:
            rest = [other for other in values if other is not value]
            node.values = rest if len(rest) > 1 else [*rest, ast.Constant(isinstance(op, ast.And))]
            yield f"without {ast.unparse(value)}"
        node.values, node.op = values, ast.Or() if isinstance(op, ast.And) else ast.And()
        yield "and for or"
        node.op = op
    if isinstance(node, (ast.If, ast.IfExp)):
        test = node.test
        for always in (True, False):
            node.test = ast.Constant(always)
            yield f"always {always}: {ast.unparse(test)}"
        node.test = test
    if isinstance(node, ast.Compare) and isinstance(node.ops[0], (ast.In, ast.NotIn)) and isinstance(node.comparators[0], ast.Tuple):
        listed = node.comparators[0].elts
        for item in listed:
            node.comparators[0].elts = [other for other in listed if other is not item]
            yield f"without {ast.unparse(item)} in the list"
        node.comparators[0].elts = listed
    if isinstance(node, ast.Assign) and (not isinstance(node.targets[0], ast.Name) or node.targets[0].id == "cause"):
        targets = node.targets
        node.targets = [ast.Name("unused", ast.Store())]
        yield f"without setting {ast.unparse(targets[0])}"
        node.targets = targets


def wrong_rules():
    tree = ast.parse(MODEL)
    rules, seen = [], {ast.unparse(tree)}
    for function in ast.walk(tree):
        if isinstance(function, ast.FunctionDef) and function.name not in NO_RULES:
            chance = {id(part) for node in ast.walk(function) if isinstance(node, ast.Assign)
                      and ast.unparse(node.targets[0]) == "self.world.tight" for part in ast.walk(node)}
            for node in ast.walk(function):
                if id(node) in chance:  # only says that a run of the script would depend on chance
                    continue
                for how in variants(node):
                    code = ast.unparse(ast.fix_missing_locations(copy.deepcopy(tree)))
                    if code not in seen:
                        seen.add(code)
                        rules.append((f"line {node.lineno}, {function.name}: {how}", code))
    return rules


def program(m):
    """The script of a machine: the statements that stand in each of its bodies."""
    class Writer(Machine):
        def write(self, lines, *statement):
            statements.setdefault(id(lines), []).append(statement)
            super().write(lines, *statement)

    statements = {}
    writer = Writer(main=m.main_lines is not None, hook=m.has_hook, signal=m.signal, guard=m.guard)
    if isinstance(m.has_hook, tuple):
        statements.clear()  # the hook runs that one by itself
    for event in m.path:
        writer.step(event)
    complete(writer)
    return writer, statements


def read(machine, writer, statements):
    """Runs a script with a model, which so far hasn't chosen where a statement stands. Returns what it expects."""
    m = machine(main=writer.main_lines is not None, hook=writer.has_hook, signal=writer.signal, guard=writer.guard)
    m.stack[0].lines, m.hook_lines = writer.top, writer.hook_lines
    if writer.main_lines is not None:
        m.stack[1].lines = writer.main_lines
    done = {}
    for _ in range(200):
        if m.status is not None:
            return m.status, m.out, m.lost, m.table
        active = m.job or m
        scope = active.stack[-1]
        text, number = statements.get(id(scope.lines), ()), done.get(scope, 0)
        done[scope] = number + 1
        if number < len(text):
            statement = text[number]
        else:
            never = number == len(text) and unfinished(scope.lines)
            statement = ("print" if never else "end"), (), "never", None
        active.start(*statement)
    return None  # it never ends


def notices(machine, writer, statements):
    """Whether a wrong model expects something else of the script."""
    global WATCHED
    WATCHED = True
    signal.setitimer(signal.ITIMER_REAL, 0.5)
    try:
        return read(machine, writer, statements) != (writer.status, writer.out, writer.lost, writer.table)
    except Exception:  # a wrong model may do anything
        return True
    finally:
        WATCHED = False
        signal.setitimer(signal.ITIMER_REAL, 0)


def late(*_):
    global WATCHED
    if WATCHED:
        WATCHED = False
        raise TimeoutError


def noticed(rule):
    """The numbers of the scripts that notice the rule: all of them, or the first if that is enough."""
    module = types.ModuleType("wrong")
    exec(compile(rule[1], "wrong", "exec"), module.__dict__)
    numbers, start = [], time.monotonic()
    for number, script in enumerate(SCRIPTS):
        if notices(module.Machine, *script):
            numbers.append(number)
            if FIRST or len(numbers) > 9 and time.monotonic() - start > 20:  # a model that never ends takes long to try
                break
    return numbers


def search(rules, machines, first):
    """For each rule the scripts that notice it."""
    global SCRIPTS, FIRST
    SCRIPTS, FIRST = [program(m) for m in machines], first
    for m, script in zip(machines, SCRIPTS):
        if read(Machine, *script) != (m.status, m.out, m.lost, m.table):
            raise ValueError(f"the model reads this script otherwise than it wrote it: {sets.name(m)}")
    sys.setrecursionlimit(400)
    signal.signal(signal.SIGALRM, late)
    with multiprocessing.get_context("fork").Pool(os.cpu_count()) as pool:
        return pool.map(noticed, rules, 2)


def choose(rules):
    """A few scripts for these rules: always the one that notices most of what is left."""
    everything = list(sets.machines())
    few, rest = [m for m in everything if len(m.path) == 1], {}
    for m in everything:
        rest.setdefault(m.set, []).append(m)
    for one, machines in rest.items():
        few += machines if one == "shapes" else random.Random(1).sample(machines, min(500, len(machines)))
    everything += sets.random_machines(1, 40000)
    found = search(rules, few, False)
    missed = [rule for rule, numbers in zip(rules, found) if not numbers]
    everything.sort(key=lambda m: len(m.path))
    chosen = {sets.name(m) for m in few if len(m.path) == 1}
    for start in range(0, len(everything), 20000):  # all at once would take too much memory
        late_found = search(missed, everything[start:start + 20000], True)
        chosen |= {sets.name(everything[start + numbers[0]]) for numbers in late_found if numbers}
        missed = [rule for rule, numbers in zip(missed, late_found) if not numbers]
    for wanted in range(3):  # three for each rule, or one if only the whole sets or a random script has it
        left = [set(numbers) for numbers in found if numbers]
        while left:
            counts = {}
            for numbers in left:
                for number in numbers:
                    if sets.name(few[number]) not in chosen:
                        counts[number] = counts.get(number, 0) + 1
            if not counts:
                break
            best = min(counts, key=lambda number: (-counts[number], len(few[number].path), number))
            chosen.add(sets.name(few[best]))
            left = [numbers for numbers in left if best not in numbers]
    return sorted(chosen, key=lambda line: (line.count(";"), line))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--choose", action="store_true")
    options = parser.parse_args()
    rules = wrong_rules()
    if options.choose:
        head = "# Chosen by `plant.py --choose`. Place, hook, the hook's signal, and the events in order."
        (HERE / "small.txt").write_text("\n".join([head, *choose(rules)]) + "\n")
    machines = list(sets.small())
    missed = [rule for rule, numbers in zip(rules, search(rules, machines, True)) if not numbers]
    for what, _ in missed:
        print("missed:", what)
    print(f"{len(rules)} wrong rules, {len(rules) - len(missed)} noticed by {len(machines)} scripts")


if __name__ == "__main__":
    main()
