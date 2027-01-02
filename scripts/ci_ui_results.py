#!/usr/bin/env python3
"""Sort the UI tests in an xcodebuild log into "failed" and "passed on retry".

  ci_ui_results.py LOG FAILED_OUT FLAKY_OUT   write the two lists (empty if there is no log)
  ci_ui_results.py --self-check

The last result printed for a test wins, so a failure counts unless a later pass follows it,
including when the run was cut off before or during the retry.
"""
import re
import sys
from pathlib import Path

# Nothing is required after the verdict, so a repetition suffix there does not matter.
# One before the verdict, as in "]' (Iteration 2 of 2) passed", is allowed too.
RESULT = re.compile(
    r"^Test Case '-\[LightstackUITests\.(\w+) (\w+)\]'(?: \([^)]*\))? (passed|failed)\b", re.M
)


def sort_results(log):
    """Return (failed, flaky) as sorted lists of "Class.test"."""
    history = {}
    for cls, test, verdict in RESULT.findall(log):
        history.setdefault(f"{cls}.{test}", []).append(verdict)
    failed = sorted(n for n, v in history.items() if v[-1] == "failed")
    flaky = sorted(n for n, v in history.items() if v[-1] == "passed" and "failed" in v)
    return failed, flaky


def self_check():
    def line(verdict, suffix="", test="testA"):
        return f"Test Case '-[LightstackUITests.Demo {test}]'{suffix} {verdict} (1.0 seconds).\n"

    started = "Test Case '-[LightstackUITests.Demo testA]' started (Iteration 2 of 2).\n"
    name = ["Demo.testA"]
    cases = {
        "all pass": (line("passed"), [], []),
        "fail then pass": (line("failed") + started + line("passed"), [], name),
        "fail twice": (line("failed") + started + line("failed"), name, []),
        "cut off before the retry": (line("failed"), name, []),
        "cut off during the retry": (line("failed") + started, name, []),
        "suffix after the verdict": (
            line("failed").replace(".\n", " (Iteration 1 of 2).\n") + line("passed"), [], name),
        "suffix before the verdict": (
            line("failed", " (Iteration 1 of 2)") + line("passed", " (Iteration 2 of 2)"), [], name),
        "mixed": (line("failed") + line("passed", test="testB") + line("passed"), [], name),
        "empty log": ("", [], []),
    }
    for label, (log, failed, flaky) in cases.items():
        got = sort_results(log)
        if got != (failed, flaky):
            sys.exit(f"error: self-check '{label}': got {got}")
    print(f"self-check: {len(cases)} cases passed")


def main():
    if sys.argv[1:] == ["--self-check"]:
        return self_check()
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    log, failed_out, flaky_out = map(Path, sys.argv[1:])
    text = log.read_text(encoding="utf-8", errors="replace") if log.is_file() else ""
    for path, names in zip((failed_out, flaky_out), sort_results(text)):
        path.write_text("".join(f"{name}\n" for name in names), encoding="utf-8")


if __name__ == "__main__":
    main()
