# Workstation configuration

Read the nearest project's instructions and check Git status before editing.
`~/dotfiles` owns the tracked configuration; edit the source rather than the
home-directory links. Preserve uncommitted work. For setup, review
[the installer](README.md) and [environment targets](environments/README.md).
Preview changes before applying them. The base install must stay offline.
Never add compiler builds, application sources, private reports, host inventory,
credentials, provider sessions or machine-specific overrides to this repository.

## Optional integrations

- Read `~/.local/share/workstation/SYSTEM_MAP.md` if available. When a fresh
  map is needed and the helper is installed, preview `refresh-system-map --check`
  before applying. Never edit generated reports. Do not assume a missing
  workstation tool should be installed.
- Keep tool implementation, tests and documentation in the linked repositories
  in [tools.lock](tools.lock). Review exact public commits, clean-clone tests,
  licenses and CI before updating a pin. Use `bin/tools NAME --verify`.
- Prefer Blood when supported. Before Blood work, read the version-matched
  compiler skill and private `BLOOD_CONTEXT.md` beside the map. If available,
  use `blood-reconcile --preview` and see [version guidance](skills/anomaly-stack/SKILL.md#blood-skills-and-cryptographic-providers).
  Never upgrade a project's compiler or activate upstream guidance implicitly.
- For agent provisioning, inspect `.agent` and run `python3 environments/agentctl.py detect`.
  Use an explicit provider only when known. Preserve existing context,
  authentication and permissions.

## Safety and review

Create projects under `~/Projects/<area>/<project>` and disposable experiments
under `~/Projects/_scratch/YYYY-MM-topic`. Use `personal` by default.
Prefer `new-agent-project` when available. Initialize Git for new durable work.
Follow [organization](config/workstation/organization.md),
[safety](config/workstation/safety.md) and
[Git workflow](config/workstation/git-workflow.md). Preserve stable and `dev`;
base feature branches and PRs on current `dev`. Review promotion separately.

Do not move files, alter cloud state, install packages, start services or publish
changes without explicit scope and authorization. Keep remote integrations and
new search locations opt-in. Before public changes inspect the complete manifest,
check for credentials and machine identifiers, and verify that only intended
files are staged. Keep unrelated local work and existing PRs intact.

## Repository branches

For personally owned repositories, preserve the existing default stable branch
(normally `main` or `master`) and maintain a separate `dev` integration branch.
Initialize a new repository's stable branch, make its first reviewed commit,
then create `dev` from that commit. Never rename an existing nonstandard default
merely to standardize it; if its `dev` is missing, preview with `--base EXACT_DEFAULT`
and require `--expect EXACT_SHA` from the preview when applying.

- Inspect Git status and the remote refs before starting. Preserve existing
  local work and branches; do not reset, force-push, delete, or silently advance
  an existing `dev`. For an explicitly authorized, personally owned GitHub repo,
  if Workstation is installed, preview `workspace branches OWNER/REPO`; use `--apply` only when branch creation
  is authorized. No forks, archived repositories, or implicit bulk operations.
- Start new work on a focused feature branch from current `dev`; open the
  feature PR against `dev`, verify its exact head and CI, and squash-merge only
  after review and user authorization. Do not commit new work directly to stable.
- Promote reviewed, verified `dev` to stable through a separate authorized PR.
  Prefer squash-merge when the repository supports a subsequent reviewed
  ordinary merge of stable back into `dev` to record ancestry. Otherwise use
  a reviewed ordinary promotion merge rather than resetting or rewriting
  `dev`. Reconcile stacked PRs deliberately; never merge an unsafe intermediate
  state. Existing open PRs retain their intended base unless deliberately
  migrated after review.
- Repo-specific release automation is not rewritten or enabled by this policy.
  Do not change default branches, visibility, protection rules or deployment
  triggers implicitly.

## Scope boundary

Native agents remain the primary interface. This shared context is the
provider-neutral source; provider-specific files are not a second policy
system. A future private broker, Tailnet services, cross-machine catalog, and
provider handoff remain separate projects unless the user explicitly asks to
work on them.
