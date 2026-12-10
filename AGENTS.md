# Instructions for Tidy

## Version management

For every PR, evaluate the version impact automatically and explain the decision in the PR description. Do not require the user to request a version bump or choose the number manually.

Use semantic versioning (`MAJOR.MINOR.PATCH`) for the public application version:

| Impact | When to use it | Example from `1.0.0` |
| --- | --- | --- |
| PATCH | Compatible bug fixes, performance improvements and minor corrections | `1.0.1` |
| MINOR | New features or functionality that preserve compatibility | `1.1.0` |
| MAJOR | Breaking changes, including architectural changes that break existing compatibility | `2.0.0` |
| No bump | Documentation, tests or maintenance that do not change shipped application behavior | Keep `1.0.0` |

- `VERSION` is the source of truth for the public version. `scripts/make-app.sh` reads it and substitutes `__VERSION__` into `CFBundleShortVersionString` in the generated app's `Info.plist`. Change `VERSION` when preparing a release; keep the placeholder in `Resources/Info.plist`.
- Keep the timestamp-based build number: the packaging script generates `CFBundleVersion` from UTC time in `YYYYMMDDHHmm` format. Preserve the `build-<timestamp>` release tags and build-number comparison used by Tidy's updater. The build number identifies individual builds and does not replace the public version.
- Before choosing the next public version, check `VERSION` on current `main` and the latest published release in `rafaelcgama/tidy`. Account for all application changes since that release and use the highest applicable increment. Reset lower components when increasing a higher one.
- Increment once per application release, not once per commit. Several PRs may share one version only when they are deliberately staged for a single release.
- The current workflow (`.github/workflows/build.yml`) publishes a release on every push to `main`. A PR that changes shipped application behavior must therefore include its appropriate `VERSION` increment before merging. Do not assume later PRs will supply a bump for an already published change. Batching several PRs into one release requires adjusting the publication workflow first.
- Documentation-only or test-only PRs do not need an application version increment, even though the current workflow may publish another build of the same version.

## Release notes and README

- Update release notes for every application release. The current workflow uses the merged PR's title and description as the release notes, falling back to the commit message for changes made without a PR. Write these for users: summarize the new behavior, improvements, fixes and any compatibility or migration requirements.
- Include the version impact, the old and new versions (or why no bump is needed), and relevant validation in the PR description. When a release intentionally combines several PRs, cover all included changes in its notes.
- Keep `README.md` current with user-visible changes in the same PR. Verify feature descriptions, button labels, permissions, build instructions and release behavior against the implementation. When refreshing it from PR history, include only changes present in the checkout and distinguish the app's capabilities from the command-line tool's.
- For application changes, run the relevant existing checks (`swift test`, or `scripts/check.sh` for a full build and test run). For documentation-only changes, verify the text against the source and run `git diff --check`; a full application build is not required.

## Safety and scope

- Keep Tidy small and explicit: maintenance runs only after the user requests it. Reuse shared actions and avoid redundant services or dependencies.
- Treat update feeds, release metadata, cache configuration and filesystem paths as untrusted. Bound work and output, validate origins and integrity, and fail closed when verification fails.
- Preserve macOS security protections and the helper's signing checks and filesystem allowlist. Do not add remote-control endpoints, arbitrary-command interfaces or broader privileges.
- Package-manager cleanup uses the tool's own supported commands inside Smart Care's single cleanup confirmation, with technical details optional. Include Homebrew autoremove only for dependencies its dry run identifies as unneeded, recheck before removal, and never present permanent tool cleanup as reversible Quarantine cleanup.
- Verify dependency source provenance and include regression tests for security-sensitive changes. Report what was tested and any limitations; never claim the app or Mac is exploit-proof.
