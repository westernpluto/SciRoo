#!/usr/bin/env python3
"""Gathers an end-to-end run (scripts/ship.sh e2e) into one report.

    scripts/e2e_report.py BUILD_DIR --live success|failure --ui success|failure

Reads BUILD_DIR/UI.xcresult and the logs and live report in BUILD_DIR/report, and writes there:
ui/ (the tour's screenshots, named after their steps), ui-tour.txt, metrics.json and metrics.txt
(launch and scroll times), and summary.md, which has all of it on one page.
"""
import argparse, json, os, re, shutil, subprocess

parser = argparse.ArgumentParser()
parser.add_argument("build")
parser.add_argument("--live", default="success")
parser.add_argument("--ui", default="success")
args = parser.parse_args()

bundle = os.path.join(args.build, "UI.xcresult")
report = os.path.join(args.build, "report")
os.makedirs(report, exist_ok=True)


def in_report(name):
    return os.path.join(report, name)


def read(name):
    try:
        with open(in_report(name), errors="replace") as file:
            return file.read()
    except OSError:
        return ""


def write(name, text):
    with open(in_report(name), "w") as file:
        file.write(text)


def xcresult(*arguments):
    """What `xcresulttool` says, or nothing."""
    try:
        return subprocess.run(["xcrun", "xcresulttool", *arguments], capture_output=True, text=True, timeout=120).stdout
    except subprocess.TimeoutExpired:
        return ""


def as_json(text):
    try:
        return json.loads(text)
    except ValueError:
        return None


def nodes(tree):
    """Every object in some JSON."""
    if isinstance(tree, dict):
        yield tree
        for value in tree.values():
            yield from nodes(value)
    elif isinstance(tree, list):
        for value in tree:
            yield from nodes(value)


def screenshots():
    """The UI tests' attachments, named after their steps."""
    exported, folder = os.path.join(args.build, "ui-export"), in_report("ui")
    shutil.rmtree(exported, ignore_errors=True)
    os.makedirs(folder, exist_ok=True)
    xcresult("export", "attachments", "--path", bundle, "--output-path", exported)
    try:
        with open(os.path.join(exported, "manifest.json")) as file:
            manifest = json.load(file)
    except (OSError, ValueError) as error:
        print("no attachments:", error)
        return
    for test in manifest:
        name = test.get("testIdentifier", "test").split("/")[-1].replace("()", "")
        for item in test.get("attachments", []):
            file = item.get("exportedFileName")
            title = re.sub(r"_[0-9]+_[0-9A-F-]{36}", "", item.get("suggestedHumanReadableName") or file or "")
            if file and os.path.exists(os.path.join(exported, file)):
                shutil.copy(os.path.join(exported, file), os.path.join(folder, re.sub(r"[^A-Za-z0-9 ._()+-]", "_", f"{name} - {title}")))
    shutil.rmtree(exported, ignore_errors=True)


def metrics():
    """What the performance tests measured, a line each."""
    tests = xcresult("get", "test-results", "tests", "--path", bundle)
    write("ui-tests.json", tests)
    found = []
    names = {node.get("nodeIdentifier") or node.get("identifier") or "" for node in nodes(as_json(tests))
             if node.get("nodeType", "Test Case") == "Test Case"}
    for test in sorted(name for name in names if name):
        for node in nodes(as_json(xcresult("get", "test-results", "metrics", "--path", bundle, "--test-id", test))):
            values = node.get("measurements")
            name = node.get("displayName") or node.get("identifier")
            if name and isinstance(values, list):
                numbers = [value for value in values if isinstance(value, (int, float))]
                if numbers:
                    found.append({"test": test, "metric": name, "unit": node.get("unitOfMeasurement", ""), "measurements": numbers})
    write("metrics.json", json.dumps(found, indent=1))
    lines = [f"{m['test'].split('/')[-1]}: {m['metric']} {sum(m['measurements']) / len(m['measurements']):.3f} {m['unit']} "
             f"(best {min(m['measurements']):.3f}, {len(m['measurements'])} runs)" for m in found]
    write("metrics.txt", "".join(line + "\n" for line in dict.fromkeys(lines)))


def count(name):
    folder = in_report(name)
    return len(os.listdir(folder)) if os.path.isdir(folder) else 0


if os.path.isdir(bundle):
    screenshots()
    metrics()

steps = [line.split("SCIROO-UI ", 1)[1].strip() for line in read("ui.log").splitlines() if "SCIROO-UI " in line]
write("ui-tour.txt", "".join(step + "\n" for step in steps))
timings = sorted({step.replace("⏱", "", 1).strip() for step in steps if step.startswith("⏱")})
measured = read("metrics.txt").splitlines()

summary = [read("report.md").strip() or "No live report: see live.log.", "", "## UI tour"]
summary += [f"- {step}" for step in steps]
summary += ["", "## Performance"] + [f"- {line}" for line in timings + measured]
summary += ["", f"Live suites: {args.live} · UI tests: {args.ui} · snapshots: {count('snapshots')} · UI attachments: {count('ui')}"]
write("summary.md", "\n".join(summary) + "\n")
print("\n".join(summary))
