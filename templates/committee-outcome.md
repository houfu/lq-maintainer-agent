# Template — committee outcome (one block per item)

Filled in by the minutes-taker, or by the person running
`/lq-maintainer:committee-prep record` from the minutes-taker's words.
The agent never fills it from minutes, chat or memory (`rules/committee.md`
CM-23). One block per item decided at the call. The blocks are saved
as `outcomes.json`; `docket.sh record` turns them into the record drafts
(`CM-24`).

## Field rules

- **Ref.** The item as it stands on the docket, for example `PR 876`.
- **Outcome.** Exactly one of the four below. Nothing else is valid.
- **Basis.** `vote`, `consensus-at-call` or `async`. Consensus at the
  call means nobody objected and no count was taken.
- **Present.** The number of members present at the call, one integer for
  the call, not per item. It is recorded so that an acceptance at a call
  of two can be read as that.
- **Next step.** One sentence. Who does what next, in plain words.
- **Owner.** A role (`the author`, `a maintainer`, `the chair`, `the
  committee`), never a name or handle.
- **Due.** A date, `YYYY-MM-DD`. An item with no due date is not
  complete.
- **Return date.** Only for a deferred item: the date it comes back.
  Leave it empty for every other outcome.

## The four outcomes

| Outcome | What it means | What it does next |
| --- | --- | --- |
| `accepted` | The committee accepts the document as written. | Leaves the docket once the log row and the status line exist. Status: Accepted, with the minutes link. |
| `agreed-in-direction` | The committee supports the direction and does not accept the document. What is still needed is named in the next step. | Stays on the docket, marked with what is still needed. Status stays Proposed. |
| `deferred` | The committee does not decide now. The reason and a return date are recorded. | Carried over with the reason and the return date. Status stays Proposed. May be shown as on hold if it waits on something outside the committee. |
| `declined` | The committee does not accept the document. | Leaves the docket once recorded. Status: Rejected. |

"Withdrawn" is the author's act and is not an outcome.

## Template

```markdown
### <ref>

- Outcome: <accepted | agreed-in-direction | deferred | declined>
- Basis: <vote | consensus-at-call | async>
- Present at the call: <integer>
- Next step: <one sentence>
- Owner: <role>
- Due: <YYYY-MM-DD>
- Return date: <YYYY-MM-DD, deferred only, otherwise leave empty>
```
