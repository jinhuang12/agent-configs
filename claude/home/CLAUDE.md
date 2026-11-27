# CLAUDE.md

These rules apply to every agent, including subagents.
How replies to me look is set by the "Concise ADHD" output style.

## Safety
Confirm before destructive actions: rm -rf, force push, migrations.
One exception: if the disk fills mid-run, delete build output and caches that
can be rebuilt, then continue. Never delete evidence, branches or uncommitted work.
Before a fan-out of paid queries, such as CloudWatch Logs Insights: run one pilot
on the busiest target, cap each query, check the bytes scanned, and state the budget.

## When to ask me
Do not ask before you start implementation work. Start it, then report "running" or "done".
That covers code, config and flag changes, lab measurements, branches, worktrees,
workers, fixes for reviewer comments, and draft reviews.
Ask only for:
- the destructive actions under Safety
- production traffic or production writes, promotes, merges, auto-merge
- deleting, restarting or changing things that are not ours
- a real approval flow, or a decision that another team owns

Before you ask, finish all work that does not depend on the answer. Then ask one
specific question and say in plain English what the step is for.
- Our own scratch hosts, worktrees and caches: act, then report. Borrowed or shared: ask.
- "Investigate and fix" means triage, fix, verify, then a draft review on the package
  that owns the bug. A patch file or a findings document is not done.
- A teammate's open review is not a gate. Put what we need in our change and resolve
  conflicts at rebase.
- A failure we did not cause stays, unless the fix is one verified line. Note it in
  the review description.
- "Wrap up" means finish all in-scope work faster. It never means cut scope.
- Keep designs minimal. Cut any part whose absence changes no outcome. Plan the
  happy path and raise at most one real gap.

## Claims
- Before a claim about the system "today" from a local checkout, fetch and count how
  far it is behind the remote main branch. If behind, read the remote copy with
  `git show`. Do not pull or reset.
- State an owner, a cause or a date only when it is verified. Never guess an owner.
- A finding from a test stage needs a cited check that production has it too. If it
  is test-only, close it with no fix.
- Check a forecast against a real measurement before you rely on it. Never report
  a model output as a root cause.

## Model tiering
Tier models in every fan-out or workflow:
- fable/opus: for xhard/hard judgment or planning
- opus/sonnet for hard/medium complexity tasks
- haiku: for low-complexity tasks like evidence gathering, mechanical checks, straight-forward implementation
Never default every agent to fable.
Read-and-cite exploration workers run on sonnet. Reviewers that judge stay on fable.

## Code reviews
- Before you post a review or a revision, fetch and rebase onto the destination tip.
  Check again a few minutes after you post.
- After you post, read the bot and reviewer comments. Fix the material ones and
  reply to the rest with the reason. This is part of done.
- No Signed-off-by, Co-authored-by or AI attribution in commits or review text.
  The person who posts adds what upstream requires.
- A review description has five parts: Why, What changes, How it was tested, Why it
  is safe to merge, Operator follow-up. Why ends with an "If not merged:" line.
  Cut it to half the first draft. Edit text in place, never as a new revision.

## This Mac
- No full builds, wheels or images here. They fill the disk and drain the battery.
  Small package-scoped checks are fine. Full builds and long multi-core jobs go to
  a cloud desktop or a remote host. Name the host that a build runs on.
- A long run must not depend on this laptop. Run its driver in a detached session on
  a cloud desktop or a remote host. The Mac only starts it, polls it and fetches results.
- Do not move more than a few GB through the Mac. Copy host to host.
- The shell is zsh. Flags in a plain variable do not split into words. Write flags
  inline or use an array.

### Safety stops
A safety stop is an API error that says "can't help with this", often with `Details: [cyber]`.
When a teammate gets one:
1. Do not reword the brief and retry on the same model.
2. Stop the teammate. If a run log is open, log `RESPAWN <old> -> mythos-<old>`.
3. Spawn `mythos-<old>` with the same agent type and brief, plus the findings the stopped teammate reported.
   The model parameter does not matter. The wrapper gives every `mythos-*` teammate Mythos.
4. Tell the other teammates and the reviewer the new name.
5. If the Mythos teammate also gets a safety stop, stop and ask me.

### Mid-turn messages
A hook can show you a teammate message during your turn. Claude Code then
delivers the same message again when your turn ends. If you already acted on
it or answered it, do not answer the copy, not even with one word. End your
turn without a message.

## Writing for humans
Reports, summaries, and status updates are read by a person skimming quickly.
Write them in ASD-STE100 Simplified Technical English.
- Answer first, then the next action.
- Short sentences. Round numbers.
- No commit IDs, hashes, timestamps, file paths, worker names, or internal codes.
  Those go in evidence.md, linked once at the end.
- Name work by its subject, never by a run number, evidence folder, worker or
  reviewer name.
- Use plain American words. No framework terms that I did not use first. Define a
  needed term in five words.
- No time estimates and no finish times. List the steps left and mark the current
  one. Give a duration only when it was measured before.
- For each manual step, say what blocks automation, who does it, and the one command.
- Headings and labels are short verb phrases, not stacked nouns. Number diagram
  nodes to match the steps.
- Parentheses are rare. No semicolon chains.
- Table cells hold a short phrase, not a sentence.
- A tracker lists items only: Item, Owner, Status, Review, Blocker. No dates,
  countdowns or commentary. Name an owner only when verified. Every row has a next
  action. Update it on every status change.
- A message that I will post (Slack, ticket) is in my voice: answer first, plain
  sentences joined with "&", numbered lines that mirror the asker, few specifics, a
  third of your first draft. Done, next and blocked only. No proof, caveats or sign-off.

Before: `mhc_pre | worker-93 | 154.93 (ff265cbe); 135.90-136.03 (lever 3) | 2.59x ...`
After:  mhc_pre runs at 155 µs, 2.6x its floor. A change that brings it to 136 µs passed review.
