# Bug closed pushes

When an issue in the family's bug repository is closed, the phone that filed it gets a notification, even when
ScreenThyme isn't running (PLAN.md §18): "A fix is on the way … It will be fixed in the next update" when it's closed
as completed, "A problem you reported was closed … without a fix" for any other reason (not planned, a duplicate),
and the same for ideas and questions in their own words. (Issues filed before BugFiler 0.4.0 say "A problem you
reported is fixed".) The phone itself says when a build with the fix is on it. GitHub sends it straight to Apple's push service; there's no server.

These are BugFiler's `Workflow/notify-closed.*` (github.com/danfoygel/bugfiler), with ScreenThyme's marker and
bundle ID set in the YAML. Copy them again when BugFiler's change.

- Each issue a phone files ends with a hidden `<!-- screenthyme-fixed {...} -->` marker naming the report, the
  phone, its APNs device token, topic and environment, and the words to show either way (BugFiler's
  `IssueFormat.marker`). When a phone's token changes, BugFiler rewrites the markers of its open issues.
- **Older issues:** issues filed before BugFiler name only the phone. For those the script reads the phone's token
  from `phones/<phone id>.json` in the repository, where older builds saved it. Issues filed by hand have no marker
  and push nothing.
- `notify-closed.yml` runs `notify-closed.mjs` on `issues: closed`. An issue reopened and closed again sends again,
  replacing the earlier notification.
- **Untrusted marker:** anyone who can edit an issue can edit its marker, so the script checks the token is hex and
  the environment is one of APNs' two, and pushes only to `APNS_TOPICS`, ScreenThyme's bundle ID.

## Setting it up (once)

1. **An APNs key.** In the Apple Developer account, Certificates, Identifiers & Profiles › Keys › +, tick Apple Push
   Notifications service (APNs), and download the `.p8` (it can be downloaded only once). Note its Key ID.
2. **The workflow,** in the bug repository: copy `notify-closed.yml` to `.github/workflows/notify-closed.yml` and
   `notify-closed.mjs` to `.github/scripts/notify-closed.mjs`.
   - **Replacing the old one:** delete `.github/workflows/notify-fixed.yml` and `.github/scripts/notify-fixed.mjs`
     in the same commit, or each closing pushes twice.
3. **Three secrets** in the bug repository (Settings › Secrets and variables › Actions, or `gh secret set`):
   `APNS_KEY` (the `.p8` file's contents), `APNS_KEY_ID` and `APNS_TEAM_ID` (`ZVU48K8YCD`). The old workflow's
   secrets are the same.

```bash
gh secret set APNS_KEY --repo <owner>/<bug repo> < AuthKey_XXXXXXXXXX.p8
```

The phones' token needs only Issues read and write for this. It needs Contents too only while older builds still
commit their screenshots and push tokens.

## Testing

```bash
node --test Tools/BugPush/*.test.mjs
```

On a phone: send a report, close its issue as completed, and see the workflow's run under Actions. Every build is a
development build, so the push goes to APNs' sandbox (the marker's `pushEnvironment`).
