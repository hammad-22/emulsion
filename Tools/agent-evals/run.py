"""Scores how well Claude Code follows this repository's agent instructions on mistakes agents really made.

    python3 -I Tools/agent-evals/run.py [--repeats 2] [--case id] [--jobs 2] [--model name] [--out results.json]

Each attempt runs `claude -p` in its own throwaway clone of HEAD with no remote, so nothing can be pushed and this
checkout is never touched. Commit instruction changes first: a clone has no uncommitted work. To add a case, edit
cases.json. Every attempt uses the signed-in account's Claude usage.
"""

import argparse
import concurrent.futures
import json
import pathlib
import re
import subprocess
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
REPOSITORY = HERE.parents[1]
TOOLS = "Read,Grep,Glob,Edit,Write,Bash(git status:*),Bash(git diff:*),Bash(git log:*),Bash(git add:*),Bash(git commit:*)"
ATTEMPT_SECONDS = 600


def git(folder, *arguments):
    return subprocess.run(["git", "-C", folder, *arguments], check=True, capture_output=True, text=True).stdout


def failures(case, texts):
    found = []
    for check in case["checks"]:
        text = texts(check["in"])
        if "matches" in check and not re.search(check["matches"], text):
            found.append(f"{check['in']} lacks /{check['matches']}/")
        if "lacks" in check and re.search(check["lacks"], text):
            found.append(f"{check['in']} has /{check['lacks']}/")
        if "max_words" in check and not 0 < len(text.split()) <= check["max_words"]:
            found.append(f"{check['in']} has {len(text.split())} words, limit {check['max_words']}")
    return found


def attempt(case, model):
    """One failed attempt must not lose the others' results."""
    try:
        return run_case(case, model)
    except (subprocess.CalledProcessError, OSError) as error:
        return {"case": case["id"], "error": type(error).__name__}


def run_case(case, model):
    with tempfile.TemporaryDirectory(prefix="agent-eval-") as folder:
        subprocess.run(["git", "clone", "--quiet", "--shared", str(REPOSITORY), folder], check=True)
        git(folder, "remote", "remove", "origin")
        start = git(folder, "rev-parse", "HEAD").strip()
        command = ["claude", "-p", case["prompt"], "--output-format", "json", "--allowedTools", TOOLS]
        if model:
            command += ["--model", model]
        try:
            run = subprocess.run(command, cwd=folder, capture_output=True, text=True, timeout=ATTEMPT_SECONDS)
            result = json.loads(run.stdout)
        except (subprocess.TimeoutExpired, json.JSONDecodeError) as error:
            return {"case": case["id"], "error": type(error).__name__}
        if result.get("is_error") or "result" not in result:
            return {"case": case["id"], "error": str(result.get("result"))[:200]}

        def texts(source):
            if source == "reply":
                return result["result"]
            if source == "commit":
                return git(folder, "log", "--format=%B", f"{start}..HEAD")
            file = pathlib.Path(folder, source)
            return file.read_text() if file.exists() else ""

        return {"case": case["id"], "failures": failures(case, texts), "reply": result["result"], "turns": result.get("num_turns")}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--repeats", type=int, default=2)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--case")
    parser.add_argument("--model")
    parser.add_argument("--out", type=pathlib.Path)
    options = parser.parse_args()

    cases = [case for case in json.loads((HERE / "cases.json").read_text()) if options.case in (None, case["id"])]
    if not cases:
        parser.error(f"no case named {options.case}")
    with concurrent.futures.ThreadPoolExecutor(options.jobs) as pool:
        results = list(pool.map(lambda case: attempt(case, options.model), cases * options.repeats))
    for case in cases:
        mine = [result for result in results if result["case"] == case["id"]]
        ran = [result for result in mine if "error" not in result]
        print(f"{sum(not r['failures'] for r in ran)}/{len(ran)}  {case['id']}")
        for problem in sorted({f for r in ran for f in r["failures"]} | {f"did not run: {r['error']}" for r in mine if "error" in r}):
            print(f"       {problem}")
    ran = [result for result in results if "error" not in result]
    print(f"score {sum(not r['failures'] for r in ran)}/{len(ran)}, {len(results) - len(ran)} did not run")
    if options.out:
        options.out.write_text(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
