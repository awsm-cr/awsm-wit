#!/usr/bin/env python3
"""Compares the components that awsm-wit makes of core modules with those of wasm-tools.

- `cases`: the tests of `wit-component`, which is what `wasm-tools component new`
  uses. The component must be valid and have the same world and canonical definitions as
  the one that comes with the test. Modules that do not fit their world must be rejected.
- `dummies`: a module that does nothing for each world of these tests, as made by
  `wasm-tools component embed --dummy-names`: with functions that are called
  synchronously, asynchronously with callbacks, and without them.

Any difference fails the run, and so does an unsupported case that works. Needs
git, and `wasm-tools` on PATH (or WASM_TOOLS). All inputs are pinned.
"""
import argparse
import collections
import concurrent.futures as futures
import difflib
import glob
import io
import json
import os
import re
import subprocess
import sys
import tarfile

from run import EXCLUDED, HERE, TOOLS_REF, TOOLS_URL, WORKERS, git

CASES = "crates/wit-component/tests/components"
TIMEOUT = 60
STYLES = {"sync": [], "callback": ["--async-callback"], "stackful": ["--async-stackful"]}

# What the module must be rejected with if a test needs something that awsm-wit
# does not support.
UNSUPPORTED = [
    (r"cm64-.*", "modules with a 64-bit memory are not supported"),
    (r"cm32-names|deduplicate-imports", "a style of names that is not supported"),
    (r"import-memory.*|realloc-shim-import-memory", "but can only import functions"),
    (r"wasm-init-task|realloc-task-hook.*|return-call-ref-realloc-shim", "threads are not supported"),
    (r"threading", "imports `[thread-new-indirect"),
    (r"threading-wasm-ld-symbols.*", "imports `__wasm_get_"),
]


class Failure(Exception):
    pass


def run(*command, status=0):
    """Runs a command, which has to exit as expected, and returns what it prints."""
    result = subprocess.run(command, capture_output=True, text=True, timeout=TIMEOUT)
    if result.returncode != status:
        raise Failure(f"{os.path.basename(command[0])} {command[1]} exited with {result.returncode}: {(result.stderr or result.stdout).strip()}")
    return result.stdout


def fetch(work):
    directory = os.path.join(work, "wit-component-" + TOOLS_REF[:12])
    if not os.path.isdir(directory):
        partial = directory + ".partial"
        os.makedirs(partial, exist_ok=True)
        repository = os.path.join(work, "wit-component.git")
        if not os.path.isdir(repository):
            subprocess.run(["git", "init", "-q", "--bare", repository], check=True)
        git(repository, "fetch", "-q", "--depth", "1", TOOLS_URL, TOOLS_REF)
        archive = git(repository, "archive", TOOLS_REF, CASES, capture_output=True).stdout
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(partial, filter="data")
        os.rename(partial, directory)
    return os.path.join(directory, CASES)


def same_world(tools, ours, expected):
    """The worlds of two components, as text."""
    left, right = (run(tools, "component", "wit", path) for path in (expected, ours))
    if left != right:
        diff = difflib.unified_diff(left.splitlines(), right.splitlines(), "wasm-tools", "awsm-wit", lineterm="", n=1)
        raise Failure("the worlds differ:\n" + "\n".join(diff))


def canon(tools, component):
    """Counts the canonical definitions of a component by what they do. How they
    find memory is left out, as awsm-wit also says so where it is not needed."""
    text = run(tools, "print", component)
    found = collections.Counter()
    for line in text.splitlines():
        match = re.search(r"\(canon ([a-z.-]+)(.*)", line)
        if match:
            options = re.findall(r" async\b|\(callback|\(post-return", match[2])
            found[" ".join([match[1], *sorted(option.strip(" (") for option in options)])] += 1
    # Functions that are imported in two versions may be lowered once or twice.
    return collections.Counter({name: 1 if name.startswith("lower") else count for name, count in found.items()})


def same_canon(tools, ours, expected):
    left, right = canon(tools, expected), canon(tools, ours)
    if left != right:
        raise Failure(f"canonical definitions differ: wasm-tools has {dict(left - right)}, awsm-wit has {dict(right - left)}")


def embed(tools, case, module, output):
    """Adds the metadata, for the world that is named like the module."""
    name = os.path.splitext(os.path.basename(module))[0]
    run(tools, "component", "embed", case, module, "--world", name, "-o", output)


def adapter_name(path):
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line.startswith(";; module name: "):
            return line.removeprefix(";; module name: ")
        if line and not line.startswith(";;"):
            break
    return os.path.splitext(os.path.basename(path))[0].removeprefix("adapt-")


def check_case(args, case):
    name = os.path.basename(case)
    out = os.path.join(args.work, "out", name)
    os.makedirs(out, exist_ok=True)
    module = os.path.join(case, "module.wat")
    if not os.path.exists(module):
        return "libraries (not run: they need a dynamic linker)"
    core, component = os.path.join(out, "core.wasm"), os.path.join(out, "component.wasm")
    embed(args.tools, case, module, core)
    adapters = []
    for path in sorted(glob.glob(os.path.join(case, "adapt-*.wat"))):
        output = os.path.join(out, os.path.basename(path) + ".wasm")
        embed(args.tools, case, path, output)
        adapters.append(f"{adapter_name(path)}={output}")
    command = [args.runner, core, component, *adapters]
    if name.startswith("error-"):
        run(*command, status=3)
        return "rejected"
    for pattern, message in UNSUPPORTED:
        if re.fullmatch(pattern, name):
            answer = run(*command, status=3)
            if message not in answer:
                raise Failure(f"should be rejected with {message!r}, not {answer!r}")
            return "unsupported"
    run(*command)
    run(args.tools, "validate", "--features", "all", component)
    same_world(args.tools, component, os.path.join(case, "component.wat"))
    same_canon(args.tools, component, os.path.join(case, "component.wat"))
    return "same"


def dummies(args, cases):
    """Yields every world of the tests with every style of functions."""
    def worlds(case):
        data = json.loads(run(args.tools, "component", "wit", "--json", "--all-features", case))
        root = data["packages"][-1]["worlds"]
        return [(case, world) for world in root]
    with futures.ThreadPoolExecutor(WORKERS) as pool:
        for found in pool.map(worlds, cases):
            for case, world in found:
                for style in STYLES:
                    yield case, world, style


def check_dummy(args, item):
    case, world, style = item
    out = os.path.join(args.work, "out", f"{os.path.basename(case)}-{world}-{style}")
    os.makedirs(out, exist_ok=True)
    core, expected, component = (os.path.join(out, name) for name in ("core.wasm", "expected.wasm", "component.wasm"))
    run(args.tools, "component", "embed", "--dummy-names", "legacy", *STYLES[style], "--all-features", "--world", "%" + world, case, "-o", core)
    try:
        run(args.tools, "component", "new", core, "-o", expected)
    except Failure:
        run(args.runner, core, component, status=3)
        return "rejected"
    run(args.runner, core, component)
    run(args.tools, "validate", "--features", "all", component)
    same_world(args.tools, component, expected)
    same_canon(args.tools, component, expected)
    return "same"


def check(args, function, item):
    try:
        return item, function(args, item), None
    except (Failure, subprocess.TimeoutExpired) as error:
        return item, "FAILED", error


def report(title, args, function, items):
    """Checks everything, and returns whether all of it is as it should be."""
    counts = collections.Counter()
    with futures.ThreadPoolExecutor(WORKERS) as pool:
        for item, result, error in pool.map(lambda item: check(args, function, item), items):
            counts[result] += 1
            if error:
                name = item if isinstance(item, str) else " ".join(item)
                print(f"FAILED {os.path.relpath(name, args.work)}: {error}")
    print(f"{title}: " + ", ".join(f"{count} {result}" for result, count in sorted(counts.items())))
    return not counts["FAILED"] and counts["same"] > 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runner", help="conformance/componentize.cr, compiled")
    parser.add_argument("--work", default=os.path.join(HERE, ".work"))
    parser.add_argument("--only", default="", help="only tests whose name contains this")
    args = parser.parse_args()
    args.runner = os.path.abspath(args.runner)
    args.tools = os.environ.get("WASM_TOOLS", "wasm-tools")
    os.makedirs(args.work, exist_ok=True)
    cases = sorted(path for path in glob.glob(os.path.join(fetch(args.work), "*"))
                   if os.path.basename(path) not in EXCLUDED and args.only in path)
    results = [report("cases", args, check_case, cases), report("dummies", args, check_dummy, list(dummies(args, cases)))]
    if not all(results):
        sys.exit(1)


if __name__ == "__main__":
    main()
