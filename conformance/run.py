#!/usr/bin/env python3
"""Compares awsm-wit with wasm-tools on real WIT packages.

- `ui/`: the tests of the reference parser, which come with the resolved
  packages that they stand for, or are invalid and must be rejected.
- `interfaces/`: packages that wasm-tools tests its encoding with, as text and
  as components.
- `components/`: components made of modules, to read the world of each.
- `wasi/`: the WASI interfaces as of every release, compared with what
  `wasm-tools component wit --json` makes of them.

Every valid package is checked in these ways, always against wasm-tools:

- resolved: awsm-wit resolves it to the same.
- printed: the files mean the same after awsm-wit printed them again.
- written: so does the resolved package written as a single file.
- encoded: wasm-tools reads the same from our encoding as from its own.
- decoded: awsm-wit reads the same from the encoding of wasm-tools, and from ours.

Any failure fails the run. Needs git, and `wasm-tools` on PATH (or WASM_TOOLS).
All inputs are pinned.
"""
import argparse
import concurrent.futures as futures
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS_URL = "https://github.com/bytecodealliance/wasm-tools.git"
TOOLS_REF = "9929c14cfcaf56a0024eb43f7e41495bcda14cbc"  # v1.264.0
UI = "crates/wit-parser/tests/ui"
INTERFACES = "crates/wit-component/tests/interfaces"
COMPONENTS = "crates/wit-component/tests/components"
WASI_URL = "https://github.com/WebAssembly/WASI.git"
WASI_REFS = {
    "v0.2.0": "70214b878af4ce45889b4ad9d26a7ac98db8931b",
    "v0.2.1": "f922a15d49f9e79e9184b5da6eca7a6f863981df",
    "v0.2.2": "8777909de3d1cb5cdaee16f98d76c572d4b88b16",
    "v0.2.3": "d93b745005555dd952fa22956c48df7bb37f822d",
    "v0.2.4": "980ca88612e567d41d50edac9d67ae2717f0ab18",
    "v0.2.5": "350457d624159902088c45e08d434d76575635fa",
    "v0.2.6": "3e5d10e2c785e82341e9c29e37e5b3d090e1f8ec",
    "v0.2.7": "8a69f1ed6ce7bfd3cfe72270b787d4d4598b721d",
    "v0.2.8": "b26023f7d540bc7f0faae24052ca887421541acf",
    "v0.2.9": "34c0258951fbd31b2e7591c5d4cdc5ebc760bcfc",
    "v0.2.10": "35ff7b69b337dc706b81a30d3025de5e4d1b10f1",
    "v0.2.11": "ed73919426173babd88ae145e31deca3d484bbd0",
    "v0.2.12": "281ba75fafcd50961ef55f9e52747afcc9b71ede",
    "v0.3.0": "3ee2a590c766594ae44a54730fc74fc27da5c609",
    "v0.3.1": "59e48bfe3fae9bf2480eb15abd8f55999eb3b395",
    "v0.3.2": "bdadbbb8cadd287cc5014c4b5a0bf76efc60291c",
    "v0.3.3": "b21c0a17b777e13af68e2a34dd4e3b4ec4523b3e",
}
# These modules have memories with custom page sizes. That is a proposal, not part
# of WebAssembly 3.0, and has nothing to do with WIT.
EXCLUDED = {"adapt-custom-page-sizes", "custom-page-sizes"}
WORKERS = 6


def git(directory, *args, **options):
    return subprocess.run(["git", "-C", directory, *args], check=True, **options)


def checkout(directory, url, refs):
    """Fetches commits and extracts their WIT files, each to a directory by its name."""
    os.makedirs(directory, exist_ok=True)
    missing = {name: ref for name, ref in refs.items() if not os.path.isdir(os.path.join(directory, name))}
    if not missing:
        return
    repository = os.path.join(directory, "repository.git")
    if not os.path.isdir(repository):
        subprocess.run(["git", "init", "-q", "--bare", repository], check=True)
    git(repository, "fetch", "-q", "--depth", "1", url, *missing.values())
    for name, ref in missing.items():
        partial = os.path.join(directory, name + ".partial")
        shutil.rmtree(partial, ignore_errors=True)
        archive = io.BytesIO(git(repository, "archive", ref, capture_output=True).stdout)
        with tarfile.open(fileobj=archive) as tar:
            wanted = [member for member in tar if member.name.endswith(".wit") or member.name.startswith((UI, INTERFACES, COMPONENTS))]
            tar.extractall(partial, wanted, filter="data")
        os.rename(partial, os.path.join(directory, name))


def packages_of_release(directory):
    """Yields the sets of WASI packages in a release, as directories by name."""
    layouts = {}
    for root, _, names in os.walk(directory):
        if any(name.endswith(".wit") for name in names):
            parts = os.path.relpath(root, directory).split(os.sep)
            variant = parts[2] if len(parts) > 2 else parts[0]
            layouts.setdefault(variant, {})[parts[1]] = root
    return layouts


def assemble(work, release, source):
    """Gives each package of a release a directory with all others in `deps`."""
    cases = {}
    for variant, packages in packages_of_release(source).items():
        for name, path in packages.items():
            target = os.path.join(work, "packages", release, variant, name)
            if not os.path.isdir(target):
                partial = target + ".partial"
                shutil.rmtree(partial, ignore_errors=True)
                shutil.copytree(path, partial)
                for other, other_path in packages.items():
                    if other != name:
                        shutil.copytree(other_path, os.path.join(partial, "deps", other))
                os.rename(partial, target)
            cases[f"wasi/{release}/{variant}/{name}"] = target
    return cases


class Expected:
    """Brings the output of wasm-tools into the form of wit_runner.cr."""

    def __init__(self, data):
        self.data = data
        self.interfaces = data["interfaces"]
        self.names = [f"{self.package(item)}" for item in self.interfaces]

    def member(self, item):
        path, at, version = self.data["packages"][item["package"]]["name"].partition("@")
        return f"{path}/{item['name']}{at}{version}"

    def package(self, item):
        return self.member(item) if item["name"] else "inline"

    def metadata(self, item):
        stability = item.get("stability", {})
        level = stability.get("stable") or stability.get("unstable") or {}
        return {"docs": item.get("docs", {}).get("contents"), "since": level.get("since"), "unstable": level.get("feature"),
                "deprecated": level.get("deprecated"), "external_id": item.get("external_id")}

    def type(self, reference):
        if reference is None or isinstance(reference, str):
            return reference
        type = self.data["types"][reference]
        if type["name"] is None:
            return self.structure(type["kind"])
        owner = type["owner"]
        name = self.names[owner["interface"]] if "interface" in owner else self.member(self.data["worlds"][owner["world"]])
        return ["name", name, type["name"]]

    def structure(self, kind):
        (form, content), = kind.items()
        if form == "type":
            return self.type(content)
        if form == "handle":
            (form, content), = content.items()
            return [form, self.type(content)]
        if form == "list":
            return [form, self.type(content), None]
        if form == "fixed-length-list":
            return ["list", self.type(content[0]), content[1]]
        if form == "map":
            return [form, *map(self.type, content)]
        if form == "result":
            return [form, self.type(content["ok"]), self.type(content["err"])]
        if form == "tuple":
            return [form, *map(self.type, content["types"])]
        if form in ("option", "stream", "future"):
            return [form, self.type(content)]
        (items,) = content.values()
        return [form, *([item["name"], item.get("docs", {}).get("contents"), self.type(item.get("type"))] for item in items)]

    def definition(self, index):
        type = self.data["types"][index]
        kind = type["kind"]
        return {**self.metadata(type), "definition": kind if isinstance(kind, str) else self.structure(kind)}

    def function(self, function):
        kind, resource = function["kind"], None
        if not isinstance(kind, str):
            (kind, resource), = kind.items()
        words = kind.split("-")
        if words in (["getter"], ["setter"]):
            words.insert(0, "freestanding")
        flags = ["async"] if "async" in words else []
        words = [{"getter": "get", "setter": "set"}.get(word, word) for word in words if word != "async"]
        return {**self.metadata(function), "kind": "-".join(words[:1] + flags + words[1:]), "resource": self.type(resource),
                "params": [[param["name"], self.type(param["type"])] for param in function["params"]], "result": self.type(function.get("result"))}

    def interface(self, index):
        interface = self.interfaces[index]
        return {**self.metadata(interface), "types": {name: self.definition(type) for name, type in interface["types"].items()},
                "functions": {name: self.function(function) for name, function in interface["functions"].items()}}

    def item(self, item):
        (form, content), = item.items()
        if form == "function":
            return self.function(content)
        if form == "type":
            return self.definition(content)
        index = content["id"]
        return {**self.metadata(content), "interface": self.names[index] if self.interfaces[index]["name"] else self.interface(index)}

    def items(self, items):
        return {self.names[int(key[10:])] if key.startswith("interface-") and key[10:].isdigit() else key: self.item(item) for key, item in items.items()}

    def packages(self):
        return {package["name"]: {
            "docs": package.get("docs", {}).get("contents"),
            "interfaces": {name: self.interface(index) for name, index in package["interfaces"].items()},
            "worlds": {name: {**self.metadata(world), "imports": self.items(world["imports"]), "exports": self.items(world["exports"])}
                       for name, world in ((name, self.data["worlds"][index]) for name, index in package["worlds"].items())},
        } for package in self.data["packages"]}


def difference(actual, expected, path=""):
    """Describes the first difference between two values."""
    if isinstance(actual, dict) and isinstance(expected, dict):
        for key in expected:
            if key not in actual:
                return f"{path}/{key}: missing"
        for key in actual:
            if key not in expected:
                return f"{path}/{key}: unexpected"
            if actual[key] != expected[key]:
                return difference(actual[key], expected[key], f"{path}/{key}")
    return f"{path}: {json.dumps(actual)[:200]} instead of {json.dumps(expected)[:200]}"


def ask(runner, jobs, timeout):
    """Has the runner answer all jobs. One that crashes or hangs only fails its own."""
    def one(chunk):
        answers = {}
        while chunk:
            text = "".join(json.dumps(job) + "\n" for _, job in chunk)
            process = subprocess.Popen([runner], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            try:
                output, _ = process.communicate(text, timeout=timeout)
            except subprocess.TimeoutExpired:
                process.kill()
                output, _ = process.communicate()
            lines = output.splitlines()
            answers.update((name, json.loads(line)) for (name, _), line in zip(chunk, lines))
            if len(lines) >= len(chunk):
                break
            answers[chunk[len(lines)][0]] = {"crash": "the runner died or took too long"}
            chunk = chunk[len(lines) + 1:]
        return answers

    jobs = list(jobs.items())
    result = {}
    with futures.ThreadPoolExecutor(WORKERS) as pool:
        for answers in pool.map(one, (jobs[i::WORKERS] for i in range(WORKERS))):
            result.update(answers)
    return result


def reference(tools, path, features):
    flags = ["--all-features"] if features is None else ["--features", ",".join(features)] if features else []
    process = subprocess.run([tools, "component", "wit", path, "--json", *flags], capture_output=True, text=True, timeout=60)
    return (json.loads(process.stdout), None) if process.returncode == 0 else (None, process.stderr.strip().split("\n")[0])


def encode(tools, path, features, target):
    """Has wasm-tools encode a package. Returns the file and an error if there is one."""
    flags = ["--all-features"] if features is None else ["--features", ",".join(features)]
    process = subprocess.run([tools, "component", "wit", path, "--wasm", "-o", target, *flags], capture_output=True, text=True, timeout=60)
    return target, process.stderr.strip() if process.returncode else None


def copies(valid, directory):
    """Copies packages. Returns the jobs that print each of their files, and where the packages are."""
    shutil.rmtree(directory, ignore_errors=True)
    jobs, roots = {}, {}
    for name, path in valid.items():
        target = os.path.join(directory, name)
        if os.path.isfile(path):
            if path.endswith(".wit"):
                os.makedirs(os.path.dirname(target), exist_ok=True)
                roots[name] = target + ".wit"
                jobs[name, roots[name]] = {"print": path}
            continue
        shutil.copytree(path, target)
        roots[name] = target
        for root, _, names in os.walk(target):
            for file in (file for file in names if file.endswith(".wit")):
                file = os.path.join(root, file)
                jobs[name, file] = {"print": os.path.join(path, os.path.relpath(file, target))}
    return jobs, roots


def compare(answer, expected):
    if "packages" not in answer:
        return answer.get("crash") or f"rejected: {answer.get('error')}"
    expected = Expected(expected).packages()
    return None if answer["packages"] == expected else difference(answer["packages"], expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runner", help="wit_runner.cr, compiled")
    parser.add_argument("--work", default=os.path.join(HERE, ".work"), help="where inputs are kept")
    parser.add_argument("--timeout", type=float, default=30, help="seconds for each batch of cases")
    options = parser.parse_args()
    tools = os.environ.get("WASM_TOOLS", "wasm-tools")
    work = os.path.abspath(options.work)

    checkout(os.path.join(work, "tools"), TOOLS_URL, {"wasm-tools": TOOLS_REF})
    checkout(os.path.join(work, "wasi"), WASI_URL, WASI_REFS)

    valid, invalid, features, expected = {}, {}, {}, {}
    ui = os.path.join(work, "tools", "wasm-tools", UI)
    for name in sorted(os.listdir(ui)):
        if name.endswith(".wit.json"):
            case = "ui/" + name[:-9]
            path = os.path.join(ui, name[:-5])
            valid[case] = next((path for path in (path, path[:-4], path[:-4] + ".wat") if os.path.exists(path)))
            features[case] = ["active"]
            with open(os.path.join(ui, name)) as file:
                expected[case] = json.load(file)
    failing = os.path.join(ui, "parse-fail")
    for name in sorted(os.listdir(failing)):
        if not name.endswith(".result"):
            case = "ui/parse-fail/" + name.removesuffix(".wit")
            invalid[case], features[case] = os.path.join(failing, name), ["active"]
    interfaces = os.path.join(work, "tools", "wasm-tools", INTERFACES)
    for name in sorted(os.listdir(interfaces)):
        path = os.path.join(interfaces, name)
        if os.path.isdir(path) or name.endswith((".wit", ".wat")):
            valid["interfaces/" + name], features["interfaces/" + name] = path, []
    components = os.path.join(work, "tools", "wasm-tools", COMPONENTS)
    for name in sorted(os.listdir(components)):
        path = os.path.join(components, name, "component.wat")
        if os.path.exists(path):
            if name in EXCLUDED:
                continue
            valid["components/" + name], features["components/" + name] = path, []
    for release in WASI_REFS:
        for case, path in assemble(work, release, os.path.join(work, "wasi", release)).items():
            valid[case], features[case] = path, None

    outputs = os.path.join(work, "outputs")
    shutil.rmtree(outputs, ignore_errors=True)

    def output(name, extension):
        path = os.path.join(outputs, extension.replace(".", "-"), name) + extension
        os.makedirs(os.path.dirname(path), exist_ok=True)
        return path

    failures = {}

    def check(name, kind, problem):
        if problem:
            failures[name, kind] = problem

    def parallel(function, names):
        with futures.ThreadPoolExecutor(WORKERS) as pool:
            return dict(zip(names, pool.map(function, names)))

    # What wasm-tools makes of the valid packages.
    for name, (data, error) in parallel(lambda name: reference(tools, valid[name], features[name]), [name for name in valid if name not in expected]).items():
        if error:
            # Some releases refer to versions that they do not contain.
            print(f"{name} is invalid: {error}")
            invalid[name] = valid.pop(name)
        else:
            expected[name] = data
    encodings = parallel(lambda name: encode(tools, valid[name], features[name], output(name, ".reference.wasm")), list(valid))

    jobs = {(name, "resolved"): {"path": path, "features": features[name], "encode": output(name, ".wasm"), "write": output(name, ".wit")} for name, path in valid.items()}
    jobs.update({(name, "rejected"): {"path": path, "features": features[name]} for name, path in invalid.items()})
    jobs.update({(name, "decoded"): {"path": path, "features": []} for name, (path, error) in encodings.items() if not error})
    files, roots = copies(valid, os.path.join(work, "printed"))
    jobs.update(files)
    answers = ask(options.runner, jobs, options.timeout)

    for name in invalid:
        answer = answers[name, "rejected"]
        check(name, "rejected", None if "error" in answer else answer.get("crash") or "accepted")
    for name in valid:
        check(name, "resolved", compare(answers[name, "resolved"], expected[name]))
    for name, target in files:
        if name not in roots:
            continue
        answer = answers[name, target]
        if "text" in answer:
            with open(target, "w") as file:
                file.write(answer["text"])
        else:
            check(name, "printed", answer.get("crash") or answer["error"])

    def same(path, features, wanted):
        data, error = reference(tools, path, features)
        if error:
            return f"wasm-tools rejects it: {error}"
        actual, wanted = Expected(data).packages(), Expected(wanted).packages()
        return None if actual == wanted else difference(actual, wanted)

    def codec(name):
        """Checks the encoding, and both ways to decode."""
        path, error = encodings[name]
        if error:
            return f"wasm-tools cannot encode it: {error}", None
        wanted, error = reference(tools, path, None)
        if error:
            return f"wasm-tools cannot read its own encoding: {error}", None
        ours = answers[name, "resolved"].get("decoded")
        return (same(output(name, ".wasm"), None, wanted),
                compare(answers[name, "decoded"], wanted) or compare({"packages": ours}, wanted))

    done = [name for name in valid if "packages" in answers[name, "resolved"]]
    for name, problem in parallel(lambda name: same(roots[name], features[name], expected[name]), [name for name in roots if (name, "printed") not in failures]).items():
        check(name, "printed", problem)
    for name, problem in parallel(lambda name: same(output(name, ".wit"), None, expected[name]), done).items():
        check(name, "written", problem)
    for name, problems in parallel(codec, done).items():
        check(name, "encoded", problems[0])
        check(name, "decoded", problems[1])

    for (name, kind), problem in sorted(failures.items()):
        print(f"FAIL {name} ({kind}): {problem}")
    for group in ("ui/", "interfaces/", "components/", "wasi/"):
        columns = {"rejected": invalid, "resolved": valid, "printed": roots, "written": valid, "encoded": valid, "decoded": valid}
        for kind, names in columns.items():
            names = [name for name in names if name.startswith(group)]
            passed = sum((name, kind) not in failures and (kind in ("rejected", "resolved", "printed") or name in done) for name in names)
            if names:
                print(f"{group:12}{kind:10}{passed:5}/{len(names)}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
