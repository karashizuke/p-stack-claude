# pstack for Claude Code (personal fork)

A personal fork of [pstack](https://github.com/cursor/plugins/tree/main/pstack) by Lauren Tan ([poteto](https://x.com/poteto)), maintained for Claude Code.

Upstream already publishes a Claude Code build of pstack at [`harness/pstack/claude-code`](https://github.com/cursor/plugins/tree/main/harness/pstack/claude-code). This repo tracks that build and layers my own changes on top.

- Upstream documentation: [README.upstream.md](./README.upstream.md)
- Synced upstream commit: [UPSTREAM_COMMIT](./UPSTREAM_COMMIT)
- What changed in each sync: [UPSTREAM_LOG.md](./UPSTREAM_LOG.md)

## Install

From a local checkout:

```
/plugin marketplace add /Users/hosoi/github/karashizuke/p-stack-claude
/plugin install pstack@karashizuke-pstack
```

From GitHub, after you push this repo:

```
/plugin marketplace add karashizuke/p-stack-claude
/plugin install pstack@karashizuke-pstack
```

Uninstall any other `pstack` plugin first, such as `pstack@cursor-plugins`. Each one uses the plugin name `pstack`, so their skills conflict.

The plugin name stays `pstack` on purpose. The skills refer to each other as `pstack:<name>`, so renaming the plugin breaks those references.

## Branches

| Branch | Contents | Edit by hand? |
| --- | --- | --- |
| `upstream` | An exact copy of `harness/pstack/claude-code`. `README.md` is renamed to `README.upstream.md`, and `UPSTREAM_COMMIT` holds the upstream SHA. | No. Only `scripts/sync-upstream.sh` writes it. |
| `main` | `upstream`, plus this README, the sync log, the marketplace file, the sync script and its workflow, and my local modifications. | Yes. |

## Sync with upstream

A GitHub Actions workflow, [`upstream-sync.yml`](./.github/workflows/upstream-sync.yml), runs `scripts/sync-upstream.sh --pr` every day at 21:23 UTC (06:23 JST). To run it now, open the **Actions** tab, select **Upstream sync**, and click **Run workflow**.

When `harness/pstack/claude-code` has changed, the script does these steps:

1. Commits the new upstream tree to the `upstream` branch and pushes it.
2. Pushes a merge of `upstream` into `main` to a new branch, `sync/upstream-<sha>`. `main` does not change.
3. Opens a PR to `main`, and closes older sync PRs that are still open.

The merge commit also has these changes:

- `version` in both `plugin.json` files is upstream's number plus `-k.1`. If upstream's number has not changed since the last sync, it is the next `-k.N`.
- A new entry at the top of `UPSTREAM_LOG.md` gives the compare link, the upstream commits, the size of the change, and the conflicts. The entry has facts only.

The script stops without a change when `main` already has the latest upstream commit, or when a PR for that commit exists in any state. A sync PR that you close does not come back the next day. The script never force-pushes, so it does not overwrite fixes that you push to a sync branch.

To merge a sync PR:

1. Complete the log entry. Say what upstream added, changed, fixed, and removed, and what that means for this fork: affected local modifications, and test results before and after the merge.
2. Merge with **Create a merge commit**. Squash and rebase remove `upstream` from the history of `main`, and the next sync then merges the same upstream changes again.
3. Run `/plugin marketplace update karashizuke-pstack` in Claude Code, or turn on auto-update for this marketplace.

### Conflicts

The script resolves a conflict in a `plugin.json` file when `main` changed only `version` in that file. Any other conflict stays in the merge commit as conflict markers. The PR then opens as a draft and lists the files. A draft PR cannot be merged until you mark it ready. If `main` changed more than `version` in a `plugin.json` file, the PR also lists that file, and you set `version` by hand.

To fix the conflicts:

```bash
git fetch origin
git switch sync/upstream-<sha>
# fix the files that the PR lists
git commit -am "Resolve conflicts with upstream"
git push origin sync/upstream-<sha>
gh pr ready
```

### Run it locally

`scripts/sync-upstream.sh --pr` does the same steps from your clone. It needs `gh`, signed in to an account that can push to this repo.

Without `--pr`, the script only commits the latest upstream tree to your local `upstream` branch. It prints the compare URL, the upstream commits, and the size of the change. It exits with no commit when `harness/pstack/claude-code` has not changed. Then merge by hand:

```bash
scripts/sync-upstream.sh   # commits the latest upstream tree to the `upstream` branch
git merge upstream         # on main; resolve conflicts if any
# add an entry to the top of UPSTREAM_LOG.md, then commit it
git push origin main upstream
```

To read upstream from another clone of cursor/plugins, set `UPSTREAM_REPO` to its path or URL.

### Repository settings

The workflow opens PRs with the built-in `GITHUB_TOKEN`. By default, that token cannot create PRs. In **Settings** > **Actions** > **General**, under **Workflow permissions**, select **Allow GitHub Actions to create and approve pull requests**. Without this setting, the workflow fails at `gh pr create`.

GitHub disables scheduled workflows in a public repo after 60 days without repository activity. If that happens, open the **Actions** tab, select **Upstream sync**, and click **Enable workflow**.

## Making changes

- To keep merges clean, add new files, such as new skills under `skills/`, instead of editing upstream files.
- When you must edit an upstream file, record it in the table below so you can review it during a merge.
- `version` in both `plugin.json` files is upstream's number plus `-k.N`. Installed copies update only when the string changes, so bump N for every local change that should reach them, and reset to `-k.1` on each upstream sync. Never reuse a string that `main` has already shipped.

## Local modifications

| File | Change | Why |
| --- | --- | --- |
| `hooks/hooks.json`, `hooks/session-start-context.md` | Added. A `SessionStart` hook that tells the agent to suggest `/pstack:poteto-mode` in one sentence for multi-file, design, or unknown-cause tasks, or a more specific command such as `/pstack:tdd`, and then do the task as usual. | Upstream makes every pstack skill except `setup-pstack` typed-only (`disable-model-invocation: true`), and its Claude Code tree has no hooks, so nothing tells the user which command fits. Adapted from [michael-denyer/pstack-claude](https://github.com/michael-denyer/pstack-claude) (MIT), which removes that flag and lets the agent invoke the skills. |
| `skills/deslop/SKILL.md` | Added. Copied from [cursor-team-kit/skills/deslop](https://github.com/cursor/plugins/tree/main/cursor-team-kit/skills/deslop) (MIT, Cursor), with a source comment. Left model-invocable, as in the original. | `poteto-mode` and its PR playbooks call `/deslop` before commit, but it ships in `cursor-team-kit`, which has no Claude Code build, so agents reported the skill as missing. |
| `skills/setup-pstack/SKILL.md` (step 5) | The panel defaults (`arena runners`, `arena cross-judge pool`) are `opus xhigh, fable xhigh`, with `sonnet xhigh` added to `interrogate reviewers`. | In Claude Code the upstream `grok-4.7-xhigh-fast` panel seat becomes the parent model, so the panel ran Opus twice. Haiku never helped and Sonnet design candidates were never picked. |

## License

MIT, same as upstream. See [LICENSE](./LICENSE). All original work is by Lauren Tan and the cursor/plugins contributors.
