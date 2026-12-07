<!-- title -->

# github-action-homebrew-bump-formula

<!-- /title -->

<!-- badges({ githubRelease: true }) -->

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/license/mit)
[![GitHub Release](https://img.shields.io/github/v/release/kitschpatrol/github-action-homebrew-bump-formula?label=Release)](https://github.com/kitschpatrol/github-action-homebrew-bump-formula/releases/latest)

<!-- /badges -->

<!-- short-description -->

**GitHub Action to bump Homebrew formulae on new releases.**

<!-- /short-description -->

## Overview

An action that wraps [`brew bump-formula-pr`](https://docs.brew.sh/Manpage#bump-formula-pr-options-formula) to ease the process of updating the formula on new project releases. It can also run on a schedule, using [`brew livecheck`](https://docs.brew.sh/Brew-Livecheck) to find and bump outdated formulae.

Works on Ubuntu and macOS runners.

This is a fork of [dawidd6/action-homebrew-bump-formula](https://github.com/dawidd6/action-homebrew-bump-formula) by [Dawid Dziurla](https://github.com/dawidd6).

## Fork changes

Changes from the original version this fork was based on:

- **One open pull request per formula**\
  If an open pull request already proposes the new version, the Action skips the formula instead of failing to push over its branch, unless `force` is set. Once a newer version's pull request is open, the Action closes the formula's older bump pull requests from the same author with a "Superseded by #N" comment, and deletes their branches. If the bump fails, the older pull requests stay open. This applies in both modes.
- **Failure summary**\
  If any formula fails to bump, the Action still tries the rest, then fails with a list of the formulae that didn't bump.
- **Formula-free taps**\
  When livecheck checks a whole tap that has no formulae, such as an empty or casks-only tap, warn and finish successfully.
- **Homebrew compatibility**\
  Run Homebrew and Git commands through `SystemCommand.safe_system`, for Homebrew versions that removed the global `safe_system` helper.
- **Pull request footer**\
  Credit this fork in the descriptions of the pull requests it opens.
- **Development tooling**\
  [Fork Tender](https://github.com/kitschpatrol/github-action-fork-tender) merges upstream changes. Releases get notes from `changelog.md`, and major version tags like `v11` follow the latest release. Unit tests cover pull request matching, and integration tests run on pull requests that change the Action.

## Getting started

To keep a tap's formulae up to date, add a scheduled workflow to the tap repository's `.github/workflows` directory:

```yaml
name: Bump Homebrew Formulae

on:
  schedule:
    - cron: '0 7 * * *'
  workflow_dispatch: {}

permissions: {}

concurrency: bump-formulae

jobs:
  bump-formulae:
    runs-on: macos-latest
    steps:
      - name: Trust tap
        run: brew trust USER/REPO

      - name: Bump formulae
        uses: kitschpatrol/github-action-homebrew-bump-formula@v11
        with:
          token: ${{ secrets.TOKEN }}
          tap: USER/REPO
          livecheck: true
```

Since Homebrew 6.0.0, commands that load formulae from a non-official tap fail until the tap is trusted, so the workflow trusts it first. See [Tap Trust](https://docs.brew.sh/Tap-Trust).

One should use the [Personal Access Token](https://github.com/settings/tokens/new?scopes=public_repo,workflow) for `token` input to this Action, not the default `GITHUB_TOKEN`, because `brew bump-formula-pr` creates a fork of the formula's tap repository (if needed) and then creates a pull request. The workflow's own `GITHUB_TOKEN` isn't used, so it needs no permissions.

The `concurrency` group stops a manual run from overlapping a scheduled one, which would push the same branch twice.

## Usage

> There are two ways to use this Action.

### Standard mode

Use if you want to simply bump the formula, when a new release happens.

Listen for new tags in workflow:

```yaml
on:
  # trigger when release got created (preferred)
  release:
    types: [released]
  # trigger on tag push
  # push:
  #   tags:
  #     - "*"
```

The Action will extract all needed information by itself, you just need to specify the following step in your workflow:

```yaml
- name: Update Homebrew formula
  uses: kitschpatrol/github-action-homebrew-bump-formula@v11
  with:
    # Required, custom GitHub access token with the 'public_repo' and 'workflow' scopes
    token: ${{secrets.TOKEN}}
    # Optional, will commit with this user name
    user_name: name
    # Optional, will commit with this user email
    user_email: email@example.com
    # Optional, additional text to prepend to the created PR's body
    message: For additional details see ${{github.event.release.html_url}}
    # Optional, will create tap repo fork in organization
    org: ORG
    # Optional, use the origin repository instead of forking
    no_fork: false
    # Optional, defaults to homebrew/core
    tap: USER/REPO
    # Optional, tap repository URL, if it isn't named USER/homebrew-REPO or isn't hosted on GitHub
    tap_url: https://example.com/tap.git
    # Optional, defaults to the tap's default branch
    branch: BRANCH
    # Formula name, required
    formula: FORMULA
    # Optional, will be determined automatically
    tag: ${{github.ref}}
    # Optional, will be determined automatically
    revision: ${{github.sha}}
    # Optional, if don't want to check for already open PRs
    force: false # true
```

### Livecheck mode

If `livecheck` input is set to `true`, the Action will run `brew livecheck` to check if any provided formulae are outdated or if tap contains any outdated formulae and then will run `brew bump-formula-pr` on each of those formulae with proper arguments to bump them.

Might be a good idea to run this on schedule in your tap repo, so one gets automated PRs updating outdated formulae.

If there are no outdated formulae, the Action will just exit.

```yaml
- name: Update Homebrew formula
  uses: kitschpatrol/github-action-homebrew-bump-formula@v11
  with:
    # Required, custom personal GitHub access token with only the 'public_repo' scope enabled
    token: ${{secrets.CUSTOM_PERSONAL_ACCESS_TOKEN}}
    # Optional, will commit with this user name
    user_name: user_name
    # Optional, will commit with this user email
    user_email: email@example.com
    # Optional, additional text to prepend to the created PR's body
    message: Bumped by a scheduled livecheck run
    # Optional, will create tap repo fork in organization
    org: ORG
    # Bump all outdated formulae in this tap
    tap: USER/REPO
    # Bump only these formulae if outdated
    formula: FORMULA-1, FORMULA-2, FORMULA-3, ...
    # Optional, if don't want to check for already open PRs
    force: false # true
    # Need to set this input if want to use `brew livecheck`
    livecheck: true
```

If only `tap` input is provided, all formulae in the given tap will be checked and bumped if needed.

## Requirements

The formula's `url` must contain its version verbatim, since `brew bump-formula-pr` builds the new URL by substituting the version string into the old one. For version `1.2.3`, a `foo-1.2.3.tar.gz` or `foo-1_2_3.tar.gz` URL is fine, `foo-123.tar.gz` is not - such formulae need `brew bump-formula-pr --url` and can't be bumped by this Action.

Formulae using the git download strategy are exempt, as they are bumped by tag and revision instead.

## Examples

- <https://github.com/kitschpatrol/homebrew-tap/blob/main/.github/workflows/bump-formulas.yml>
- <https://github.com/dawidd6/action-homebrew-bump-formula/blob/master/.github/workflows/test.yml>
- <https://github.com/dawidd6/ba-bump/blob/master/.github/workflows/bump.yml>
- <https://github.com/ablinov/declutter/blob/master/.github/workflows/bump_homebrew_formula.yml>
- <https://github.com/jesseduffield/lazygit/blob/master/.github/workflows/ci.yml>
- <https://github.com/stephan-hesselmann-by/homebrew-BlueYonder/blob/master/.github/workflows/update-tap.yml>
- <https://github.com/crunchtime-ali/brew-formula-updater/blob/master/.github/workflows/main.yml>
- <https://github.com/asciidoc-py/asciidoc-py/blob/main/.github/workflows/release.yml>
- <https://github.com/bow-swift/nef/blob/master/.github/workflows/bump-formula.yml>
- <https://github.com/dandavison/delta/blob/main/.github/workflows/cd.yml>
- <https://github.com/GitTools/GitVersion/blob/main/.github/workflows/homebrew.yml>
- <https://github.com/wormi4ok/evernote2md/blob/master/.github/workflows/publish.yml>
- <https://github.com/snyk/driftctl/blob/main/.github/workflows/homebrew.yml>

## Background

### Implementation notes

The `package.json` is included simply to track metadata and run scripts.

The Action runs `main.rb` with `brew ruby`. Pull request matching lives in `lib/bump_pull_requests.rb`. To run its tests:

```sh
brew install-bundler-gems --add-groups=formula_test
brew ruby test/bump_pull_requests_test.rb
```

## Maintainers

[kitschpatrol](https://github.com/kitschpatrol)

## Acknowledgments

Thanks to [Dawid Dziurla](https://github.com/dawidd6) and contributors for the original [action-homebrew-bump-formula](https://github.com/dawidd6/action-homebrew-bump-formula).

## License

[MIT](license.txt) © Dawid Dziurla (Original action)

[MIT](license.txt) © [Eric Mika](https://ericmika.com) (Fork changes)
