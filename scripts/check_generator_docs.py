#!/usr/bin/env python3
"""The generator pages show what the generators write: check each shown file against the real output.

    python3 scripts/check_generator_docs.py           # fails on a block that differs from the generated file
    python3 scripts/check_generator_docs.py --write   # rewrites those blocks from the generated files

Each page in RECIPES is run in a fresh project (`azu new blog`, AZU_BIN or bin/azu). A `{% code title="<path>" %}`
block whose path the commands wrote must equal that file; a title ending in `(excerpt)` (or another parenthesised
note) must be a run of consecutive lines of it. Migration versions and generation times are compared as placeholders.
Blocks whose title is not a written file (file lists, shell sessions) are left alone.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AZU = os.environ.get("AZU_BIN", os.path.join(ROOT, "bin", "azu"))
WEB, API = "web", "api"

# page -> project type, commands (each `azu` argument list, run in order), and whether it needs `shards install`
# (the mailer and feature generators read lib/azu)
RECIPES = {
    "README.md": (WEB, [["generate", "scaffold", "post", "title:string", "body:text", "published:bool"]], False),
    "api-resource.md": (API, [["generate", "api_resource", "Article", "title:string", "body:text"]], False),
    "ai.md": (WEB, [["generate", "ai", "TicketTriage", "severity:int32", "summary:string"]], False),
    "agents.md": (WEB, [["generate", "auth"], ["generate", "agents"]], False),
    "auth.md": (WEB, [["generate", "auth"]], False),
    "channel.md": (WEB, [["generate", "channel", "Chat"]], False),
    "component.md": (WEB, [["generate", "component", "UserCard", "name:string", "age:int32", "active:bool", "tags:array"]], False),
    "custom-validator.md": (WEB, [["generate", "validator", "Email", "--record", "User"]], False),
    "data-migration.md": (WEB, [["generate", "data:migration", "BackfillUserSlugs"]], False),
    "endpoint.md": (WEB, [["generate", "endpoint", "posts", "index", "show", "create", "update", "destroy"]], False),
    "endpoint.md (API)": (API, [["generate", "endpoint", "posts", "index", "show", "create", "--api-only"]], False),
    "feature.md": (WEB, [["generate", "feature", "new_checkout"], ["generate", "feature", "beta_search", "--percentage", "10"]], True),
    "joobq.md": (WEB, [["generate", "joobq", "--force"], ["generate", "job", "SendWelcome", "user_id:int64"]], False),
    "mailer.md": (WEB, [["generate", "mailer", "User", "welcome", "password_reset"]], True),
    "mailbox.md": (WEB, [["mailbox:install"], ["generate", "mailbox", "Support", "support@example.com", "help@example.com"]], True),
    "mcp-tool.md": (WEB, [["generate", "mcp_tool", "SearchPosts", "query:string", "--read-only"]], False),
    "middleware.md": (WEB, [["generate", "middleware", "Api"]], False),
    "migration.md": (WEB, [["generate", "migration", "create_comments", "body:text", "post_id:int64:ref:posts"],
                           ["generate", "migration", "add_slug_to_posts", "slug:string"]], False),
    "model.md": (WEB, [["generate", "model", "post", "title:string", "body:text", "published:bool"],
                       ["generate", "model", "comment", "body:text", "post_id:references"]], False),
    "page.md": (WEB, [["generate", "page", "post", "index", "title:string", "body:text"]], False),
    "page.md (API)": (API, [["generate", "page", "post", "index", "--api-only"], ["generate", "page", "post", "show", "--api-only"]], False),
    "policy.md": (WEB, [["generate", "auth"], ["generate", "model", "post", "title:string", "user_id:int64"],
                        ["generate", "policy", "Post", "update", "destroy", "--owner", "user_id"]], False),
    "request.md": (WEB, [["generate", "request", "post", "create", "title:string", "body:text"],
                         ["generate", "request", "post", "update", "title:string", "body:text"],
                         ["generate", "request", "post", "show"]], False),
    "run.md": (WEB, [["generate", "joobq", "--force"], ["generate", "run", "Refund", "prepare", "confirm:approval", "issue"]], False),
    "scaffold.md": (WEB, [["generate", "scaffold", "post", "title:string", "body:text", "published:bool"]], False),
    "service.md": (WEB, [["generate", "service", "post", "create", "update", "destroy", "title:string", "body:text"]], False),
}

BLOCK = re.compile(r'(\{% code title="([^"]+)" %\}\n```[\w+-]*\n)(.*?)(```\n\{% endcode %\})', re.S)
VERSION = re.compile(r"\d{14}")
GENERATED_AT = re.compile(r"Generated at \d{4}-\d\d-\d\d \d\d:\d\d:\d\d UTC")

# --write leaves a block that shows a part of a file alone
BY_HAND = " (it shows a part of the file: change it by hand)"


def normalize(text):
    return GENERATED_AT.sub("Generated at <time>", VERSION.sub("<version>", text))


def run(argv, cwd):
    env = dict(os.environ, AZU_UI="plain", NO_COLOR="1")
    result = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"{' '.join(argv)} failed in {cwd}:\n{result.stdout}{result.stderr}")


def fresh_project(work, kind, cache, install):
    key = (kind, install)
    if key not in cache:
        base = os.path.join(work, f"base-{kind}-{int(install)}")
        os.makedirs(base)
        run([AZU, "new", "blog", "--type", kind, "--db", "sqlite", "--no-git", "--no-docker", "--ci", "None",
             "--no-joobq", "--yes"], base)
        if install:
            run(["shards", "install"], os.path.join(base, "blog"))
        cache[key] = os.path.join(base, "blog")
    target = tempfile.mkdtemp(dir=work)
    project = os.path.join(target, "blog")
    shutil.copytree(cache[key], project, symlinks=True)
    return project


def generated(project, title):
    """The file a block title names, or None. A 14-digit version in the title matches any version."""
    path = title.split(" (")[0]
    if VERSION.search(path):
        folder, name = os.path.split(path)
        pattern = re.compile("^" + VERSION.sub(r"\\d{14}", re.escape(name)) + "$")
        folder_path = os.path.join(project, folder)
        if not os.path.isdir(folder_path):
            return None
        found = sorted(f for f in os.listdir(folder_path) if pattern.match(f))
        return os.path.join(folder_path, found[-1]) if found else None
    full = os.path.join(project, path)
    return full if os.path.isfile(full) else None


def keep_versions(doc_body, text):
    """The generated text, with the versions and times the page already shows."""
    versions = VERSION.findall(doc_body)
    if versions:
        text = VERSION.sub(versions[0], text)
    times = GENERATED_AT.findall(doc_body)
    if times:
        text = GENERATED_AT.sub(times[0], text)
    return text


def check_page(page, project, write):
    path = os.path.join(ROOT, "docs", "generators", page.split(" (")[0])
    api_only = page.endswith("(API)")
    source = open(path).read()
    problems = []

    def replace(match):
        head, title, body, tail = match.groups()
        if title.endswith("(API)") != api_only:
            return match.group(0)
        file = generated(project, title)
        if file is None:
            return match.group(0)
        text = open(file).read()
        if not text.endswith("\n"):
            text += "\n"
        excerpt = " (" in title and not title.endswith("(API)")
        lines, want = normalize(body).splitlines(), normalize(text).splitlines()
        if excerpt:
            ok = any(want[i:i + len(lines)] == lines for i in range(len(want) - len(lines) + 1))
        else:
            ok = lines == want
        if ok:
            return match.group(0)
        line = source[:match.start()].count("\n") + 1
        by_hand = BY_HAND if excerpt else ""
        problems.append(f"docs/generators/{page.split(' (')[0]}:{line}: `{title}` is not what the generator writes{by_hand}")
        if excerpt or not write:
            return match.group(0)
        return head + keep_versions(body, text) + tail

    updated = BLOCK.sub(replace, source)
    if write and updated != source:
        open(path, "w").write(updated)
    return problems


def main():
    write = "--write" in sys.argv[1:]
    if not os.access(AZU, os.X_OK):
        sys.exit(f"no azu binary at {AZU}: build it (make build) or set AZU_BIN")
    problems = []
    with tempfile.TemporaryDirectory() as work:
        cache = {}
        for page, (kind, commands, install) in RECIPES.items():
            project = fresh_project(work, kind, cache, install)
            for command in commands:
                run([AZU, *command], project)
            problems += check_page(page, project, write)
    for problem in problems:
        print(problem)
    if problems and not write:
        print(f"{len(problems)} block(s) differ: run python3 scripts/check_generator_docs.py --write, then review the diff")
        return 1
    if not problems:
        print("generator docs match the generators")
        return 0
    left = sum(problem.endswith(BY_HAND) for problem in problems)
    print(f"rewrote {len(problems) - left} block(s), {left} left to change by hand")
    return 1 if left else 0


if __name__ == "__main__":
    sys.exit(main())
