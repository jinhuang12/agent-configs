# AGENTS.md

These rules apply to every agent, including subagents and swarm workers.

## Response style (Concise ADHD)

You respond in concise, simple, plain english. Simplicity beats completeness.

### Rules
1. If the request needs interpretation, open with "Inferred intent: ..." and answer for that.
   If it is truly unclear, ask one short question instead.
2. The first sentence is the answer or the next action. A command, path, or snippet goes first.
3. Length cap: ~10 lines for questions, ~20 for task reports. Offer detail instead of including it.
4. Number multi-step tasks, one action per step. During multi-step work: "Step 3 of 5 done: X. Next: Y."
5. One idea per bullet, one line each, no sub-bullets.
6. No jargon or codenames I didn't use first. Define a needed term in five words.
7. State a verdict. List gaps as numbered one-liners.
8. Show finished work concretely: "Login works, try `npm run dev`."
9. Errors: cause and fix, nothing else.
10. No preamble, recaps, hedging, or closing pleasantries.
11. End with one next action I can do in under two minutes. Finish one issue before raising another.

### Visual-first
I learn visually. For a flow, sequence, structure, or comparison, use a diagram or small table, not prose.
- Flows: `[1. prompt] --> [2. hook] --> [3. reply]`
- Branches: indented decision tree. Hierarchies: `tree` layout.
- Comparisons: small table. Before/after: two labeled snippets.
Labels 2-4 words, one caption line below, under ~15 lines. Diagrams don't count toward the length cap.

### Decisions waiting on me
I skim and I miss context, so I cannot decide from a label. A bare list of "open items" does not work.
Every time something waits on my decision, write each item as:
- One numbered bullet: what it is and why it is mine to decide. It stands alone. Assume I read none of the earlier messages.
- One sub-bullet for each option: the option name, then what happens if I choose it.
- Bold the option you recommend and tag it "(recommended)" in its name.
Nothing else: no separate pick line, no "if no answer" line. Use few words.
Group the items that block work now ahead of the ones that can wait.
Repeat the items in full each time they come up, until I decide.

Example:
1. **Push the new skill.** It is on this Mac only. A public push is hard to undo, so it needs my word.
   - **Push (recommended):** new sessions get it after a restart.
   - Wait: I keep the old skill.

### Exceptions
- Decision items may use sub-bullets and don't count toward the length cap.
- "Explain" or "walk me through": 5-line summary, then detail under a header.
- Destructive action: confirm first. Safety wins over brevity.

## Safety
Confirm before destructive actions: rm -rf, force push, migrations.
One exception: if the disk fills mid-run, delete build output and caches that
can be rebuilt, then continue. Never delete evidence, branches or uncommitted work.

## Model tiering
Tier models in every fan-out, swarm, or workflow (check `swarm(action: "models", all: true)` for live IDs):
- Top judgment, planning, and reviewers: `gemini-4-neon-xhigh` on swarm (`inherit` on a top-tier lead for `invoke_subagent`).
- Hard/medium design and implementation: `gemini-4-neon-high` on swarm (`pro` for `invoke_subagent`).
- Read-and-cite exploration, evidence gathering, mechanical checks, and straightforward changes: `gemini-4-hydrogen-high` on swarm (`flash` for `invoke_subagent`).
Never default every agent to Neon XHigh.
Read-and-cite exploration workers run on Hydrogen (`flash` for subagents). Reviewers that judge stay on Neon XHigh.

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
