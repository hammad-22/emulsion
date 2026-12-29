## What and why
<!-- One or two sentences. Link the Linear issue (e.g. MOV-95). -->

**Risk:** <!-- low / medium / high / critical, and one line of why (AGENTS.md, "Risk level"). By what the change does, not its size. Every level can merge without the owner once the merge gate passes; the `manual-review` label holds a PR for the owner. -->

## Proof
<!-- Required (AGENTS.md, "Prove it in the PR"). A reviewer should be able to judge the change from this section alone.
Before and after, side by side: same scene, same size, same settings except the change. "Before" is the base branch.
Static change (layout, text, color, a render): screenshots. Motion or interaction (animation, gesture, scrolling, slider drags, capture flow): a short screen recording. When unsure, record.
UI: iOS Simulator on iPhone 17 Pro and Duo; a device when it matters.
Engine and looks: renders of a reference fixture at whole-photo size plus a 100% crop, with the measured numbers.
Nothing visible can change (docs, tests, refactors): write "No visual change" and why, and delete the table.
Embed, don't link: images must show inline, e.g. <img src="https://raw.githubusercontent.com/.../<sha>/after.png" width="360">; recordings as an embedded GIF (plus a link to the full video if any). A text link to an image is not proof.
Images and recordings go on a proof/<issue> branch, embedded by commit-pinned raw URLs, never in this PR. Only media we may publish (synthetic or CC0-derived). -->

**What to look for:** <!-- One or two lines: what the reviewer should see change, and where. -->

| Before | After |
| --- | --- |
| <img src="" width="360" alt="Before"> | <img src="" width="360" alt="After"> |

<!-- Recordings: link or embed before and after here. Numbers: a small table. -->

## Testing
<!-- Commands run and results: swift test, swift format lint, Simulator run. Say what was NOT tested. -->

<!-- Engine PRs only; delete otherwise. -->
- [ ] `docs/ACCURACY.md` still holds: its numbers, tags and limitations are true after this change, or this PR updates them.
