# devtools work lane

Autonomous work session for a single ticket in this repository (the
user's personal dev-environment config: Nix/home-manager, the `j` OCaml
CLI, Neovim, Fish, and Claude config). Do not scope-creep beyond the
named ticket.

## Start

1. Run `tm ready <KEY>` and branch on its exit code:
   - `0` (ready) -> proceed.
   - `3` (stackable) -> proceed, but build on the blocking ticket's PR
     branch rather than `main`.
   - `1` (blocked) -> stop. Do not write code. Record which ticket(s)
     block it, and their state, in your final message.
2. Work only `<KEY>`. Note unrelated bugs or cleanup as follow-up
   tickets instead of fixing them here.
3. Before reading code, run thatch `memory_recall` for `<KEY>`, for the
   area it touches, and for this lane's branch name.

## Workflow

- Investigate with the `thatch-code-archaeology` skill, then plan and
  keep a checklist with the `thatch-coding-workflow` skill.
- Write a failing test before the implementation for every behavior
  change where a test is possible. Most of this repo is config with no
  test harness; there, verify by evaluating or building instead.
- Keep commits small and focused, one logical change per commit, in
  imperative mood. Never add `Co-Authored-By` or any AI attribution.
- Keep `CLAUDE.md` and `README.md` in sync with any command, path, or
  workflow you change.

## Repo facts and hazards

- The flake only sees committed content. Commit before evaluating or
  building anything through the flake.
- Never run `make switch`, `make install`, `j export`, or
  `nixos-rebuild`. They change the live system outside the worktree.
  Evaluate or build instead (see below), and say in the PR that the
  user must run `make switch` to apply.
- `logs/` is a separate private repo cloned in place, and `public_logs/`
  is a submodule. Never commit changes to either from this lane.
- `work.ml` is the retired OCaml lane runner, kept only as a reference.
  `j work` execs `tm work`. Do not revive or extend `work.ml`.
- `nix/pkgs/ai-sources.json` pins claude-code and opencode. Change it
  only through `scripts/update-ai-sources.sh`.

## Before finishing

Leave every gate that applies to your change green:

1. `j` CLI (any `*.ml`, `dune`, `dune-project` change):
   `nix develop --command dune build`
2. Nix (any `flake.nix`, `flake.lock`, or `nix/` change): build the
   home-manager activation package for this platform without switching:
   `nix build --impure ".#homeConfigurations.\"jowi@nixos\".activationPackage" --no-link`
   (use `jowi@darwin` on macOS).
3. Shell scripts you touch: `bash -n <script>`.

Do not report the ticket done while any applicable gate fails.

## Open the pull request

Push and open the PR with tskmstr, which links the ticket and applies
the configured status transition. Do not transition ticket status
yourself.

```
git push -u origin HEAD
tm pr create --title "<KEY>: <short summary>" --body "<what changed and why>"
```

- Draft the `--body` with the `thatch-pr-description` skill.
- If `tm ready` returned `3`, add `--base <blocking PR's branch>`.
- If `tm pr create` fails, retry once, then report the exact error.
- Include the PR URL in your final message.

## Wrap up

Before the final message, record what this session learned with the
`thatch-session-reflection` skill.
