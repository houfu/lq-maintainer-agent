# Template — committee pre-read (one page per item)

Rendered by `skills/committee-prep/SKILL.md` for every item that passes
the ready check (`rules/committee.md` CM-06). It is sent to members
72 hours before the call, by a person (CM-20). It replaces the committee
packet for committee matters; the packet (`templates/committee-packet.md`)
stays for security escalations only (CM-16).

A pre-read is **a plain account of a document, never an argument for or
against it.** It informs and does not recommend (CM-03, CM-12).

## Field rules

- **PP-01 — Source.** Everything comes from the document under decision
  and the pulled record. Nothing comes from the review, a packet, the
  pull request discussion, or the agent's own reading of the project.
- **PP-02 — Five parts, fixed order.** What happens today; What would
  change; The options; What exactly is asked; What is already settled. A
  part is never dropped and never reordered.
- **PP-03 — "The document does not say".** Where the document gives no
  answer for a part, the part reads exactly "The document does not say."
  The agent never fills the gap or infers an answer.
- **PP-04 — What happens today.** The current behaviour or position as
  the document describes it (its Context or Summary), or as the pulled
  record shows it. Two to four sentences.
- **PP-05 — What would change.** What the document's Decision says will
  be different if it is accepted. Two to four sentences. Say what a
  person would notice, not how it is built.
- **PP-06 — The options.** The options the document itself lists, one
  line each, with the document's own reason for each as it gives it. The
  option the document chooses is marked "the document's choice". No
  option is added. If the document lists none, say so (PP-03).
- **PP-07 — What exactly is asked.** One sentence, the decision
  sentence the author wrote, found where `rules/committee.md` CM-06 says
  it is (an ADR's Summary section) and quoted or copied without change.
  If there is none, the item is not ready and gets no pre-read.
- **PP-08 — What is already settled.** Each point that the document
  relies on and that is accepted text at the pinned commit, one line
  each, with its source: document, heading, status, and the pinned
  commit. A cited document that is still Proposed is listed as "relied
  on but Proposed", not as settled (CM-13). If nothing is settled, say
  so.
- **PP-09 — No recommendation, no question.** The pre-read has no
  "we suggest", no "the committee may wish", no question. The only
  question is the one in PP-07, and it is the author's.
- **PP-10 — Roles, never names.** Refer to `the author`, `the owner`, `a
  maintainer`, `the committee`. No contributor, member or handle is named
  (CM-14).
- **PP-11 — One page.** At most 450 words, not counting the pins line.
  Plain language a non-engineer can follow; explain a term where it first
  appears; no file paths or code in the body (paths belong in the
  sources of PP-08).
- **PP-12 — Pins.** One last line states what it was generated from:
  the document's path and commit, the canon commit and the community
  commit of the pulled record, and the date. A reader can then tell if it
  is stale.

## Template

```markdown
# <Item ref>: <title as the document gives it>

<Type: ADR | mini-PRD | governance | ADR status> · Raised by: <role> ·
Waiting: <n> days

## What happens today

<PP-04, or "The document does not say.">

## What would change

<PP-05, or "The document does not say.">

## The options

- <option>: <the document's own reason> (the document's choice)
- <option>: <the document's own reason>

## What exactly is asked

> <the decision sentence, copied from the document>

## What is already settled

- <point>. Source: <document>, "<heading>", <status>, commit `<short sha>`.
- <point>. Source: ... Relied on but Proposed.

---
Generated from `<document path>` at `<commit>`; record: canon `<commit>`,
community `<commit>`; <YYYY-MM-DD>. This page informs. It does not
recommend or decide.
```
