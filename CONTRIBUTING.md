# Contributing

Bug reports, fixes and feature ideas are welcome. This is a small, single-maintainer project, so please open an
issue to talk about anything bigger than a small fix before you spend time on it.

## Reporting a bug

Use the [bug report form](https://github.com/sethkor/redback-pvoutput/issues/new/choose). Include your OS,
`bash --version`, and the script's output with **every credential removed**. Security problems go through
[SECURITY.md](SECURITY.md), not an issue.

## Making a change

1. Fork the repo and branch from `main`.
2. Keep to plain bash plus the tools the script already uses (`curl`, `jq`, `base64`, GNU `date`); it has
   to run on Linux and on macOS (with `gdate` from Homebrew's `coreutils`).
3. Run the checks CI runs:

   ```sh
   shellcheck ./*.sh tests/*.sh
   tests/test.sh
   ```

   `tests/test.sh` runs the script against a stub `curl`, so it needs no network and no credentials. Add a test
   there for any behaviour you change or bug you fix.
   Changing a workflow under `.github/workflows/`? Lint it with [zizmor](https://docs.zizmor.sh/) too
   (`zizmor .github/workflows`).
4. Open a pull request describing what changed and why. CI runs ShellCheck and the tests on Ubuntu and macOS, and
   zizmor on the workflows.

## Releases

Only the maintainer releases: from main, with Actions → Release → Run workflow and a version such as `v0.2.0`. A pushed
tag doesn't release anything, so every release's provenance verifies against `main` (README, Setup). Released tags
can't be moved or deleted.

By contributing you agree that your work is licensed under the repository's [GPL-3.0 license](LICENSE), and to follow
the [code of conduct](CODE_OF_CONDUCT.md).
