<!--
TEMPLATE: mini-PRD. Copy it into the project's mini-PRD folder (`canon:mini-prds` in the canon map) as short-name.md.

HEADER SHAPE: one `- **Field:** value` line per field, straight after the title,
no blank line between them. Why: a person reads it as a plain list and a
parser reads it with one pattern. Write `n/a` where a field does not apply yet.
Decision words (exactly one): Draft, Proposed, Accepted, Rejected, Superseded,
Withdrawn, written with the date: `Proposed (2026-12-23)`.
Delivery words (exactly one): not open, open for contribution, in progress,
shipped. The decision and the delivery are two separate facts: a mini-PRD can
be Accepted and not open.

The body below is a neutral standard body. The project's existing mini-PRDs
follow their own body; follow those when you write for this project, and keep
this header.
Delete this comment before you open the pull request.

Run the check on your own file before you open the pull request, from your
clone of the project, with the plugin's folder in place of <plugin>:
  sh <plugin>/skills/triage/scripts/check-adr.sh <your-file> --kind mini-prd
-->
# <Short title of the proposal>

- **Decision:** Draft (<YYYY-MM-DD>)
- **Delivery:** not open
- **Owner:** <role or handle of the person who owns this proposal>
- **Linked issue:** <#number, or n/a>
- **Related ADRs:** <ADR numbers, or n/a>
- **Decision record:** n/a
- **Effort:** <rough size, for example small, medium, large>
- **Contributor profile:** <who could take this on, in a sentence>

## Decision asked

> <One sentence the committee can accept, defer or decline as written.>

## Problem

<What is wrong or missing today, and for whom.>

## Users

<Who is affected, and how.>

## Scope

<What this proposal covers.>

## Out of scope

<What it deliberately leaves out.>

## Acceptance

<How a reviewer will know it is done.>

## Open questions

<What is still undecided.>
