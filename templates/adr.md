<!--
TEMPLATE: architecture decision record (ADR). Copy it into the project's ADR folder (`canon:adr` in the canon map)
as ADR-XXXX-short-name.md (keep `XXXX` until the pull request merges; the number is
given at merge by a person, read from `reconcile-record.sh --next-number`, then rename
the file to `NNNN-short-name.md`).

HEADER SHAPE: one `- **Field:** value` line per field, straight after the title,
no blank line between them. Why: a person reads it as a plain list and a
parser reads it with one pattern. Write `n/a` where a field does not apply yet.
Status words (exactly one): Draft, Proposed, Accepted, Rejected, Superseded,
Withdrawn. Write the status with its date: `Proposed (2026-12-23)`.
"Decided by" names a body (for example the committee), never a person.
Delete this comment before you open the pull request.

Run the check on your own file before you open the pull request, from your
clone of the project, with the plugin's folder in place of <plugin>:
  sh <plugin>/skills/triage/scripts/check-adr.sh <your-file> --kind adr
-->
# ADR-XXXX — <short title of the decision>

- **Status:** Draft (<YYYY-MM-DD>)
- **Proposed on:** <YYYY-MM-DD>
- **Decided on:** n/a
- **Decided by:** n/a
- **Basis:** n/a
- **Minutes:** n/a
- **Owner:** <role or handle of the person who owns this record>
- **Supersedes:** n/a
- **Superseded by:** n/a
- **Pull request:** <#number, or n/a before it is opened>
- **Tracking issue:** <#number, or n/a>
- **Number:** ADR-XXXX

## Summary

<One paragraph: what is decided and why it matters. The decision sentence a reader can quote.>

## Context

<Why this is open. What exists today. What forces act on it.>

## Decision drivers

- <A reason that weighs on the choice>

## Options considered

### Option A — <name>

<What it is, what it costs, what it gives up.>

### Option B — <name>

<What it is, what it costs, what it gives up.>

## Decision

<The option chosen, in one paragraph, in the active voice.>

## Not decided here

<What this record leaves open on purpose, so no one reads it as settling more than it does.>

## Consequences

<What becomes easier, what becomes harder, what must change as a result.>

## Cross-references

- <Related ADRs, issues, pull requests and documents, each with a link>
