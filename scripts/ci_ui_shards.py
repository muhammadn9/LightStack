#!/usr/bin/env python3
"""Split the UI test classes in LightstackUITests/ into balanced CI shards.

  ci_ui_shards.py --shard 1 --of 4   print the -only-testing arguments for a shard
  ci_ui_shards.py --check --of 4     verify every class is in exactly one shard

Classes are discovered from the sources, so new ones are picked up automatically.
"""
import argparse
import re
import sys
from pathlib import Path

TARGET = "LightstackUITests"
TEST_DIR = Path(__file__).resolve().parent.parent / TARGET

# Comments and string literals can hold braces or "func test", so blank them first.
NOISE = re.compile(
    r'//[^\n]*'
    r'|/\*.*?\*/'
    r'|(#+)"""[\s\S]*?"""\1|(#+)"[^\n]*?"\2'
    r'|"""(?:\\[\s\S]|[^\\])*?"""'
    r'|"(?:\\\((?:[^()\n]|\((?:[^()\n]|\([^()\n]*\))*\))*\)|\\.|[^"\\\n])*"',
    re.S,
)
TOKEN = re.compile(
    r'(?P<open>\{)|(?P<close>\})'
    # "class func" / "class var" are members, not type declarations.
    r'|\b(?P<kind>class|extension|struct|enum|actor|protocol)[ \t]+'
    r'(?!(?:func|var|let|subscript|override)\b)(?P<type>[A-Za-z_][\w.]*)'
    r'|(?P<mods>(?:\b(?:private|fileprivate|static|class)[ \t]+)*)'
    r'\bfunc[ \t]+(?P<test>test\w*)[ \t]*\([ \t\n]*\)'
)


def discover(test_dir=TEST_DIR):
    """Return {class name: number of test methods}."""
    classes, tests = set(), {}
    for path in sorted(test_dir.rglob("*.swift")):
        source = NOISE.sub(" ", path.read_text(encoding="utf-8"))
        depth, pending, scopes = 0, None, []  # scopes: (body depth, kind, name)
        for match in TOKEN.finditer(source):
            if match["open"]:
                depth += 1
                if pending:
                    scopes.append((depth, *pending))
                    pending = None
            elif match["close"]:
                if scopes and scopes[-1][0] == depth:
                    scopes.pop()
                depth -= 1
            elif match["kind"]:
                pending = (match["kind"], match["type"])
                if match["kind"] == "class":
                    classes.add(match["type"])
            elif not match["mods"] and scopes:
                body, kind, name = scopes[-1]
                if body == depth and kind in ("class", "extension"):
                    tests.setdefault(name, set()).add(match["test"])
        if depth != 0:
            sys.exit(f"error: unbalanced braces while reading {path.name}")
    unknown = sorted(set(tests) - classes)
    if unknown:
        sys.exit(f"error: test methods in extensions of unknown classes: {', '.join(unknown)}")
    return {name: len(methods) for name, methods in tests.items()}


def split(counts, total):
    """Greedy, largest class first, into the shard with the fewest tests."""
    shards = [[] for _ in range(total)]
    loads = [0] * total
    for name in sorted(counts, key=lambda n: (-counts[n], n)):
        index = loads.index(min(loads))
        shards[index].append(name)
        loads[index] += counts[name]
    return shards


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--shard", type=int, help="1-based shard number to print")
    mode.add_argument("--check", action="store_true", help="verify the split")
    parser.add_argument("--of", type=int, required=True, help="number of shards")
    args = parser.parse_args()
    if args.of < 1 or (args.shard is not None and not 1 <= args.shard <= args.of):
        parser.error("--shard must be between 1 and --of")

    counts = discover()
    if not counts:
        sys.exit(f"error: no test classes found in {TEST_DIR}")
    shards = split(counts, args.of)
    # An empty shard would give xcodebuild no filter, which runs the whole suite.
    if not all(shards):
        sys.exit(f"error: {len(counts)} classes cannot fill {args.of} shards")

    if args.check:
        assigned = [name for shard in shards for name in shard]
        if sorted(assigned) != sorted(counts):
            sys.exit("error: some classes are missing or in more than one shard")
        for number, shard in enumerate(shards, 1):
            print(f"shard {number}: {len(shard)} classes, {sum(counts[n] for n in shard)} tests")
        print(f"total: {len(counts)} classes, {sum(counts.values())} tests")
    else:
        for name in shards[args.shard - 1]:
            print(f"-only-testing:{TARGET}/{name}")


if __name__ == "__main__":
    main()
