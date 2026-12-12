"""A GitHub Actions workflow's jobs against the runner rules (#558).

Run, never imported:
python3 -I ga-runner-flags.py [--rules=<standards file>] <workflow>... Standard
library only, so it reads by indentation what it needs: the triggers under
on:, and per job its runs-on, if:, environment: and whether it deploys. Prints
JSON [{file, job, rule, why, environment?}], one per broken rule:

  fork-prs-on-self-hosted     a pull_request or pull_request_target trigger
                              and a self-hosted job no if: keeps to the
                              repo's own branches
  deploy-on-self-hosted       a deploy job on a self-hosted runner
  deploy-without-environment  a deploy job with no environment:, so no
                              protection rule can hold it

A self-hosted job is one whose runs-on has self-hosted, or can land on a pool
the standards file's ## Runner rules names (#819), on lines of the form

  - Pool label: `build-pool`          (one or more labels)
  - Runner picker: `owner/repo/.github/workflows/runner-picker.yml`

A runner picker's outputs reach a pool, except the one named fallback, also
when a later job passes them on as its own output.

A deploy job's environment is returned as {environment} on a
deploy-environment line for the caller to check for protection rules.
"""

import json
import re
import sys

KEY = re.compile(r"^( *)([A-Za-z0-9_.-]+)\s*:(?:\s+(.*))?$")
DEPLOY = re.compile(r"\bdeploy|\bpublish\b|\brelease\b", re.I)
OWN_REPO = re.compile(r"head\.repo\.(full_name|fork)|github\.repository\b")
RULE = re.compile(r"^\s*[-*]\s+(pool labels?|runner pickers?)\s*:(.*)$", re.I)


def runner_rules(path):
    """The pool labels and picker workflows ## Runner rules names."""
    pools, pickers, inside = set(), set(), False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f.read().splitlines():
            if line.startswith("## "):
                inside = line[3:].strip().lower() == "runner rules"
                continue
            m = RULE.match(line.replace("**", "")) if inside else None
            if not m:
                continue
            values = re.findall(r"`([^`]+)`", m.group(2)) or m.group(2).split(",")
            # a value is its first word: what follows is prose about it
            values = [v.split()[0].rstrip(".;:") for v in values if v.strip()]
            if m.group(1).lower().startswith("pool"):
                pools.update(v.lower() for v in values)
            else:
                pickers.update(v.split("@")[0].lower() for v in values)
    return pools, pickers


def reads_picker(text, sources):
    """Whether text reads an output, other than fallback, of one of the jobs."""
    read = r"\bneeds\.([A-Za-z0-9_-]+)\.outputs(?:\.|\[')([A-Za-z0-9_-]+)"
    return any(src in sources and out != "fallback" for src, out in re.findall(read, text))


def picker_jobs(jobs, pickers):
    """The jobs that call a runner picker, or pass its pick on as an output."""
    found = set()
    for job, body in jobs.items():
        uses = re.search(r"^\s*uses\s*:\s*['\"]?([^\s'\"#@]+)", "\n".join(body), re.M)
        if uses and any(("/" + uses.group(1).lower()).endswith("/" + p) for p in pickers):
            found.add(job)
    while True:
        more = {job for job, body in jobs.items() if job not in found
                and re.search(r"^\s+outputs\s*:", "\n".join(body), re.M)
                and reads_picker("\n".join(body), found)}
        if not more:
            return found
        found |= more


def indent(line):
    return len(line) - len(line.lstrip(" "))


def blocks(lines, start, base):
    """The child keys of the block starting after line start, at more than base indent."""
    out, cur, child = {}, None, None
    for line in lines[start:]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if indent(line) <= base:
            break
        m = KEY.match(line)
        if m and (child is None or len(m.group(1)) == child):
            child = len(m.group(1))
            cur = m.group(2)
            out[cur] = [line]
        elif cur is not None:
            out[cur].append(line)
    return out


def flags(path, name, pools, pickers):
    with open(path, encoding="utf-8", errors="replace") as f:
        lines = f.read().splitlines()
    top = blocks(["x:"] + lines, 1, -1)
    on = " ".join(top.get("on", []) + top.get('"on"', []))
    fork_prs = re.search(r"\bpull_request(_target)?\b", on) is not None
    out = []
    jobs = blocks(top.get("jobs", ["jobs:"]), 1, 0)
    picked = picker_jobs(jobs, pickers)
    for job, body in jobs.items():
        text = "\n".join(body)
        # everything under runs-on:, whether scalar, list, mapping or folded
        own = blocks(body, 1, indent(body[0]))
        runs_on = "\n".join(own.get("runs-on", [])).partition(":")[2]
        if "matrix." in runs_on:
            runs_on += "\n" + "\n".join(own.get("strategy", []))
        runs_on = re.sub(r"(^|\s)#.*", "", runs_on)
        labels = {l.lower() for l in re.findall(r"[A-Za-z0-9_.-]+", runs_on)}
        self_hosted = bool(labels & (pools | {"self-hosted"})) or reads_picker(runs_on, picked)
        # only the job's own if: (at its keys' indent), never a step's
        keys = min((indent(l) for l in body[1:] if l.strip()), default=0)
        guard = re.search(r"^ {%d}if\s*:(.*)$" % keys, text, re.M)
        guarded = guard is not None and OWN_REPO.search(guard.group(1)) is not None
        env = re.search(r"^ {%d}environment\s*:\s*(\S.*)?$" % keys, text, re.M)
        steps = "\n".join(l for l in body if re.match(r"^\s*(-\s*)?(run|uses|name)\s*:", l))
        deploys = DEPLOY.search(job) is not None or DEPLOY.search(steps) is not None
        row = {"file": name, "job": job}
        if fork_prs and self_hosted and not guarded:
            out.append(dict(row, rule="fork-prs-on-self-hosted",
                            why="a fork's pull request can run on a self-hosted runner"))
        if deploys and self_hosted:
            out.append(dict(row, rule="deploy-on-self-hosted",
                            why="a deploy job runs on a self-hosted runner"))
        if deploys and env is None:
            out.append(dict(row, rule="deploy-without-environment",
                            why="a deploy job with no environment, so no protection rule holds it"))
        elif deploys:
            value = (env.group(1) or "").strip().strip("'\"")
            if not value:
                nm = re.search(r"^\s+name\s*:\s*(\S+)", text[env.end():], re.M)
                value = nm.group(1).strip("'\"") if nm else ""
            out.append(dict(row, rule="deploy-environment", environment=value))
    return out


def main(argv):
    out, args, rules = [], argv[1:], (set(), set())
    if args and args[0].startswith("--rules="):
        rules = runner_rules(args.pop(0)[len("--rules="):])
    for arg in args:
        path, _, name = arg.partition("=")
        out.extend(flags(path, name or path, *rules))
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
