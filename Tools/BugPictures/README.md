# BugPictures

Bug reports filed before BugFiler committed their pictures to the bug repository under `reports/<id>/` and linked
them as `https://github.com/<owner>/<bug repo>/blob/main/reports/<id>/<n>.jpg?raw=true`. BugFiler's fallback does
the same when GitHub refuses its upload. Such a link works only for someone signed in to github.com. The app's issue
view (Alerts › Bugs › an issue) shows GitHub's rendered HTML with no session, so these pictures show as broken
images. Pictures uploaded as user-attachments load there.

`reupload.py` uploads each committed picture as a user-attachment (the call BugFiler and `gh issue create --attach`
make, with gh's own token) and rewrites the issue's body to link the upload. The committed files stay where they are.

```bash
Tools/BugPictures/reupload.py <owner>/<bug repo> --issues 1-62            # dry run: what it would change
Tools/BugPictures/reupload.py <owner>/<bug repo> --issues 1-62 --apply    # upload and edit; prints the backup dir
python3 Tools/BugPictures/reupload_test.py
```

- Before each edit it saves the issue's old body to the backup directory. That directory holds report text: delete it
  once the issues look right.
- Running it again skips issues that are already converted. An upload can't be deleted, so don't run it with
  `--apply` against a repository you don't mean to change.
- It edits only issue bodies. Links in comments stay as they are.
