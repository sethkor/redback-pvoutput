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

Versions follow [semver](https://semver.org/), where only a major version may break something from 1.0. For 0.x, where
semver promises nothing, the rule here is that a minor version may and a patch version never does. The version number
is the breaking-change signal, so there is no separate notice in the release notes. What a user has to do about a
breaking change goes in the README.

Only the maintainer releases: from main, with Actions → Release → Run workflow and a version such as `v0.2.0`. A pushed
tag doesn't release anything, so every release's provenance verifies against `main` (README, Setup). The
version has to be above the last one.

The tag is pushed with `RELEASE_TAG_KEY`, a secret of the `release` environment, which only `main` can deploy to: the
private half of a deploy key with write access to this repository alone. Without it the release stops before tagging.
Two rulesets cover every tag: `release tags` lets only administrators move or delete one, and `release tags: creation`
lets only administrators and deploy keys make one. They're apart because a bypass covers its whole ruleset: in one, the
key could move and delete tags too. Never add another deploy key with write access: the creation ruleset would let it
make tags as well.

A run that fails after tagging leaves the tag. If it has no release yet, not even a draft, and no higher version has
been tagged since, the owner's "Re-run failed jobs" (GitHub allows it for 30 days) goes on from there. Otherwise delete
any draft and release again with the next version.

Someone who had the key could push branches, workflows included, and so make tags and releases here, but not merge to
`main`; such a release fails the provenance check in README, Setup. If it may have leaked, delete
the deploy key, remove any branch, tag or release nobody meant to make, then make a new pair and replace the secret.

By contributing you agree that your work is licensed under the repository's [GPL-3.0 license](LICENSE), and to follow
the [code of conduct](CODE_OF_CONDUCT.md).
