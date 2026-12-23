# Inconsistency with stated positions (IC-NN)

Normative rules for the LQ Maintainer Agent (v0.9). Loaded whole by
`skills/review-pr/SKILL.md` and `skills/review-issue/SKILL.md` where the
review checks a change against the project's stated positions. Every
rule carries a stable ID (`IC-NN`). An inconsistency you cite in a
receipt carries its own instance ID, `IC-1`, `IC-2` and so on, written
without a leading zero. Do not confuse the two: `IC-04` is a rule here,
`IC-4` is the fourth inconsistency on one item.

Companion rules and templates: `rules/conduct.md` (`CD-09`, a conflict
with canon is not automatically wrong), `rules/anchoring.md` (what the
change claims to rest on), `rules/decision-scoping.md` (settled and
residual decisions, a different job), `rules/canon-map.md` (the link
rule), `rules/confidence.md` (the confidence and fairness readings this
file never overrides), and the footer v3 fields and visible sections in
`templates/receipt-pr.md` (`RP-24` to `RP-27`) and
`templates/receipt-issue.md` (`RI-16` to `RI-18`).

The purpose is narrow. A reviewer, and later a person at the
committee's weekly call, should be able to see which stated positions a
change does something different from, round by round, without the agent
having told anyone what to make of it. The agent finds and cites. People
decide, on GitHub and at the call.

## What counts, and how it is cited

- **IC-01 — Cite what the change is inconsistent with, and stop there.**
  For each stated position the change does something different from,
  the review writes one citation and one short explanation. It does not
  say whether the difference is right or wrong, good or bad, allowed or
  forbidden. It does not weigh the difference against the change's
  merits. `CD-09` governs: a conflict with canon is not automatically
  wrong, so the review reads that rule and stays consistent with it. An
  inconsistency is cited and never judged.
- **IC-02 — "Stated" means accepted text at the pinned canon commit.**
  A position is stated only when the pulled record shows the document
  with status `Accepted` at the canon commit the review pinned. A draft,
  an ADR whose status is `Proposed`, a mini-PRD that is not accepted,
  and a change in an unmerged pull request never count as stated, and
  are never listed as inconsistencies. A review that has no pulled
  record, or whose record does not reach the pinned commit, does not
  guess from memory: it lists nothing, and says in its coverage
  statement that the check was not run and why.
- **IC-03 — A `Proposed` ADR may be mentioned, outside the list.** When
  the change conflicts with an ADR that is `Proposed`, the review may
  say so in one plain line beside the list, worded "proposed, not
  stated", with the ADR's number and link. That line is not an
  inconsistency, carries no `IC-n` ID, takes no state, and does not
  enter the footer.
- **IC-04 — A citation has four parts.** The document (its path in the
  canon repository), the heading anchor (the lower-case slug of the
  heading in that document at that commit, `[a-z0-9-]+`, never text from
  the contribution), the document's status at that commit, and the canon
  commit read (the full 40-hex SHA). The deck links the document at the
  commit and the anchor. The anchor, the status and the commit are
  enumerated fields in the footer. The document path comes from the
  pulled record, never from the contributor's words.
- **IC-05 — The explanation is one or two plain sentences.** It says
  what the change does that the stated text does not say, in the
  agent's own words: the change's behaviour on one side, the stated
  text's silence or contrary wording on the other. It quotes no
  contributor text beyond identifiers. It uses no verdict words (wrong,
  violates, breaks, must be rejected, acceptable). It lives in the
  visible body only, never in the footer.

## What the review never does with an inconsistency

- **IC-06 — No question for the committee, no recommendation on how it
  should rule.** The agent words no question for the committee, drafts
  no agenda line, and says nothing about how the committee should
  decide. It does not suggest an amendment, an ADR, or a supersession
  as the way out. Where `CD-09` would call for a drafted amendment, that
  is a separate, individually approved human step and not part of this
  list.
- **IC-07 — Nothing here is a reason to merge, close or table an item.**
  An inconsistency does not move the lane, the tier, the outcome, the
  burden grade or a UAT gate. It is never a blocker, and it never lifts
  a blocker. It is never listed under Next steps as something to
  resolve. It is a fact the reader can look up, and that is all.
- **IC-08 — A listing is not a finding.** An inconsistency is not an
  `F-n` finding and takes no severity, scope or confidence. If the
  change has a defect that happens to touch the same document, the
  finding rules apply to the defect and this file applies to the
  citation, separately.

## States, and how each is established

- **IC-09 — Three states.** `open`, `closed-by-push` and
  `closed-by-decision`. No other value is valid, and the footer holds
  nothing else in this field.
- **IC-10 — `open`.** At the head this round reviewed, the change still
  does what the cited text does not say, and the text is still the
  accepted text at the commit read. A new inconsistency enters as
  `open`.
- **IC-11 — `closed-by-push`.** A later head removes the conflict. The
  review re-reads the same document at the pinned commit, re-reads the
  change at the new head, and finds the difference gone. The visible
  entry names the head at which it closed. Nothing else closes an
  inconsistency by push: the contributor's say-so, a reply on the
  thread, or a commit message that claims to fix it does not.
- **IC-12 — `closed-by-decision`.** The pulled record shows a decision
  that changes the stated text, so the cited text no longer says what it
  said when the entry was opened. This is established from the record at
  a newer canon commit: the document's accepted text or status differs
  there, or a decision-log row accepts a superseding document. The
  visible entry names the new canon commit and the row or document that
  changed it. A maintainer's ruling to the agent, a recorded answer in
  the footer's `rulings`, and a pull request that proposes the change do
  not close an inconsistency. Only the record does.
- **IC-13 — A closed inconsistency can return.** If a later head brings
  back a difference from a position that was closed by a push, the entry
  keeps its ID and first head and reads `open` again, with a visible
  line saying it returned and at which head. If the closing decision is
  later superseded, the same applies.
- **IC-14 — The issue profile has no head.** An issue is not reviewed at
  a head, so `first_head` reads `n-a`, and an inconsistency on an issue
  can be `open` or `closed-by-decision` only. A change that arrives as a
  pull request is a new item with its own list, and carries nothing over
  automatically.

## Carried from round to round

- **IC-15 — An inconsistency is carried by its ID and first head.** The
  first round to cite it gives it the next free `IC-n` for the item and
  records `first_head`, the head at which it was first cited. Later
  rounds keep both. An ID is never renumbered, reused or dropped while
  the item is open. A closed entry stays in the list, marked closed, so
  the history reads in order.
- **IC-16 — The visible section shows state by round.** The receipt's
  `### Inconsistencies with stated positions` section carries one entry
  per inconsistency: the citation, the explanation, and a state line for
  each round (the head, and open, closed by push, or closed by
  decision). The footer carries the current state only. When the same
  inconsistency is cited again at the same head and the same canon
  commit, the earlier entry is reused, not rewritten.
- **IC-17 — The list is checked every round.** Each re-review re-reads
  the cited documents at the commit the round pinned. If the canon
  commit moved, the review says so, and re-establishes each state
  against the new commit before carrying it forward.

## Where it appears

- **IC-18 — The deck cites and does not judge.** The reading deck shows
  the panel with the footer's citation and state for each entry over the
  visible explanation. Its wording states that each entry is cited, not
  judged. It never colours an open entry as a failure, never offers a
  merge, close or table step beside it, and never words a question.
- **IC-19 — The record informs and never decides.** A published review
  record may show the list and its states. It shows no `rulings` and no
  maintainer decision, which are the maintainer's words to the agent and
  never the decision of record. The decision of record is on GitHub and
  in the committee's minutes.
