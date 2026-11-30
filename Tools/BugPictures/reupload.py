#!/usr/bin/env python3
"""Re-uploads pictures that bug reports link from the bug repository's reports/ folder as GitHub user-attachments.

Reports filed before BugFiler (and BugFiler's fallback, when the upload is refused) commit each picture under
reports/<id>/ and link it as https://github.com/<repo>/blob/<ref>/reports/<id>/<n>.jpg?raw=true. Those links show
only to someone signed in to github.com, so the app's issue view (GitHub's rendered HTML, no session) shows them
broken. A user-attachments link loads there. This uploads each such picture as BugFiler does (the call
`gh issue create --attach` makes) and rewrites the issue's body to link the upload.

    Tools/BugPictures/reupload.py <owner>/<bug repo> [--issues 1-62] [--apply] [--backup DIR]

Without --apply it only lists what it would change. With it, each issue's old body is saved under --backup first
(a new temporary directory unless given; it holds report text, so delete it once the issues look right). Running it
again skips what's already converted. It uses gh's token (`gh auth token`), which GitHub accepts for this upload.
"""

import argparse
import json
import mimetypes
import os
import re
import subprocess
import sys
import tempfile
import urllib.parse


def picture_links(body, repo):
    """Each link to a picture committed in `repo`'s reports/ folder: (the whole link, the file's path)."""
    pattern = re.compile(r"https://github\.com/" + re.escape(repo) +
                         r"/blob/[^/\s]+/(reports/[^\s)\"'<>?#]+)(?:\?raw=true)?")
    return [(m.group(0), m.group(1)) for m in pattern.finditer(body)]


def rewrite(body, repo, uploaded):
    """`body` with each picture link replaced by its upload's URL (`uploaded`: path → URL); links without one stay."""
    for link, path in picture_links(body, repo):
        if path in uploaded:
            body = body.replace(link, uploaded[path])
    return body


def parse_range(text):
    low, _, high = text.partition("-")
    return int(low), int(high or low)


def gh(*args, data=None):
    return subprocess.run(["gh", *args], check=True, capture_output=True, input=data).stdout


def upload(repo_id, path, content, token):
    name = os.path.basename(path)
    kind = mimetypes.guess_type(name)[0] or "application/octet-stream"
    query = urllib.parse.urlencode({"name": name, "content_type": kind, "repository_id": repo_id})
    with tempfile.NamedTemporaryFile() as file:
        file.write(content)
        file.flush()
        result = subprocess.run(
            ["curl", "-sS", "-X", "POST", "-w", "\n%{http_code}",
             "-H", "Authorization: Bearer " + token, "-H", "Accept: application/vnd.github+json",
             "-H", "Content-Type: application/octet-stream", "--data-binary", "@" + file.name,
             "https://uploads.github.com/user-attachments/assets?" + query],
            check=True, capture_output=True, text=True)
    answer, _, status = result.stdout.rpartition("\n")
    if status != "201":
        sys.exit(f"upload of {path} answered {status}: {answer[:300]}")
    return json.loads(answer)["url"]


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("repo", help="the bug repository, owner/name")
    parser.add_argument("--issues", type=parse_range, help="a number or a range, e.g. 1-62 (default: all)")
    parser.add_argument("--apply", action="store_true", help="upload and edit (otherwise only list)")
    parser.add_argument("--backup", help="where to save the old bodies (default: a new temporary directory)")
    args = parser.parse_args()

    issues = []
    for line in gh("api", "--paginate", f"repos/{args.repo}/issues?state=all&per_page=100",
                   "-q", ".[] | select(.pull_request == null) | {number, body}").decode().splitlines():
        issue = json.loads(line)
        if args.issues and not args.issues[0] <= issue["number"] <= args.issues[1]:
            continue
        if picture_links(issue["body"] or "", args.repo):
            issues.append(issue)
    issues.sort(key=lambda issue: issue["number"])
    if not issues:
        print("No issue links a committed picture.")
        return

    if args.apply:
        token = gh("auth", "token").decode().strip()
        repo_id = json.loads(gh("api", f"repos/{args.repo}"))["id"]
        backup = args.backup or tempfile.mkdtemp(prefix="bug-pictures-")
        os.makedirs(backup, exist_ok=True)
    uploaded = {}
    for issue in issues:
        number, body = issue["number"], issue["body"]
        paths = list(dict.fromkeys(path for _, path in picture_links(body, args.repo)))
        if not args.apply:
            print(f"#{number}: {len(paths)} picture(s): {', '.join(paths)}")
            continue
        for path in paths:
            if path not in uploaded:
                content = gh("api", f"repos/{args.repo}/contents/{path}", "-H", "Accept: application/vnd.github.raw")
                uploaded[path] = upload(repo_id, path, content, token)
        with open(os.path.join(backup, f"{number}.md"), "w") as file:
            file.write(body)
        gh("api", "-X", "PATCH", f"repos/{args.repo}/issues/{number}", "--input", "-",
           data=json.dumps({"body": rewrite(body, args.repo, uploaded)}).encode())
        print(f"#{number}: {len(paths)} picture(s) re-uploaded")
    if args.apply:
        print(f"Old bodies: {backup} (delete it once the issues look right)")
    else:
        print(f"{len(issues)} issue(s). Run again with --apply to upload and edit them.")


if __name__ == "__main__":
    main()
