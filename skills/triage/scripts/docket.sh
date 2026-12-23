#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "docket: python3 missing (fail-closed: nothing written)" >&2; exit 2; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """lq-maintainer-agent -- skills/triage/scripts/docket.sh

The committee's weekly docket as ONE self-contained page, and the record
drafts that follow the call. The docket only lists. It ranks nothing,
recommends nothing and words no question: the decision asked on each row is
the item's own decision sentence, taken from its document, never written
here. The script never posts, pushes, labels or merges; the record drafts are
plain files for a person to hand over.

Usage:
  docket.sh build  (--items items.json | --items-from-gh REPO --label committee)
                   --reconcile reconcile.json --call-date YYYY-MM-DD --out DIR
                   [--previous docket.json] [--previous-outcomes outcomes.json]
                   [--pre-reads DIR] [--recorded REF,REF] [--today YYYY-MM-DD]
  docket.sh record --docket docket.json --outcomes outcomes.json --out DIR
                   [--log-file decisions/README.md]
  docket.sh --strings

build
  Inputs: items.json, reconcile.json (from reconcile-record.sh), and optionally
  last week's docket.json and outcomes.json.
  The decision sentence on each item is the one the author wrote: for an ADR,
  the quotable sentence in its Summary section; for a mini-PRD, the quoted
  sentence under its "Decision asked" heading (none written means the item
  is not ready). It is never written here.
  --items-from-gh reads issues and pull requests carrying the label with
  read-only `gh` (list, and the issue events for the date the label was
  applied). Whatever it cannot know (decision sentence, readiness, type, who
  raised it) is marked missing, never invented, and the item is Not ready.
  Output: DIR/docket.json  DIR/docket.md  DIR/docket.html
  Rows are oldest-label-date first (ties by reference). States:
    on-hold    the item names what it waits for (on_hold_for), or it was
               deferred last time with a return date after this call
    not-ready  no decision sentence, or any of the four checks (header,
               status, owner, decision_sentence) is false or not checked, or
               the item is a draft
    ready      none of the above
  Not-ready and on-hold rows are listed with their waiting time and marked
  "Not ready for this call". The chair decides which ready items the call
  takes. An item whose last outcome was agreed-in-direction or deferred stays.
  An item whose last outcome was accepted or declined leaves the docket only
  once its record is written: until then it stays on the page in its own
  section, "Decided, record not yet written", with what is missing (the
  decision-log row, and the status line for an ADR or mini-PRD). It is kept
  in docket.json under "decided" and carried forward by --previous, week
  after week.
  --recorded REF,REF  the items whose record a person has now written (for
  example "PR 101,PR 108"). They leave the page and are listed in docket.json
  under "left" and on the page. A name that is not waiting for its record is
  refused. Without it, nothing leaves.
  --pre-reads DIR  where relative pre-read paths resolve (default: the folder
  holding items.json, or the current folder with --items-from-gh). A path that
  leaves DIR is refused. When a pre-read file is there and readable its text
  goes into the page under the item (escaped), so the page can be sent on by
  itself; when it is not, its path is shown as plain text, not a link.
  The page is one file: no external requests, no JavaScript, inline CSS,
  system fonts. All item text is escaped. Same inputs and --today, same bytes
  (--today defaults to today's date and sets "generated_at").
  --strings prints, as JSON, every fixed piece of wording the script writes
  itself (a test rebuilds the page from these and the items).

record
  Validates outcomes.json against docket.json: every outcome is one of
  accepted (Accepted), agreed-in-direction (Agreed in direction), deferred
  (Deferred), declined (Declined); has a basis (vote, consensus-at-call,
  async), a next step, an owner role and a due date; a deferred item has a
  return date that is not before the call; the call date matches the docket;
  "present" is a whole number; no ref appears twice; and every ref is on the docket. A ready item with no outcome
  is listed as "no outcome recorded". All errors are listed; nothing is
  written if any.
  Output: DIR/minutes-outcomes.md  DIR/decision-log-rows.md
          DIR/status-lines.md      DIR/carry-over.json
  These four are drafts and fragments. Never hand them over as files at a path
  that exists: a file handed over replaces the whole file there.
  --log-file PATH  the current decisions/README.md, read by the caller at the
  community pin. It also writes DIR/decisions-README.merged.md: that file
  byte for byte with the new rows added directly after the last row of the
  decision table, and nothing else changed. That is the only draft that is a
  whole file. It uses the table's own column order. If the table is not found,
  its columns are not the five of a decision row (date, decision, canonical
  record, minutes, status), or the file is not valid UTF-8, nothing is written
  and the exit code is 1 with the reason on stderr. With no accepted or
  declined outcome there is nothing to add and no merged file.

Exit codes: 0 done; 1 input unreadable or invalid (reason on stderr, nothing
written); 2 usage or python3 missing.
"""

import calendar
import datetime
import html
import json
import os
import re
import subprocess
import sys

DOCKET_SCHEMA = "lq-maintainer-agent:docket:v1"
RECONCILE_SCHEMA = "lq-maintainer-agent:reconcile:v1"
CARRY_SCHEMA = "lq-maintainer-agent:carry-over:v1"
OUTCOMES = ("accepted", "agreed-in-direction", "deferred", "declined")
BASES = ("vote", "consensus-at-call", "async")
ROLES = ("contributor", "maintainer", "committee-member", "agent")
CHECKS = ("header", "status", "owner", "decision_sentence")
CHECK_WORDS = {"header": "no fixed header", "status": "no status line",
               "owner": "no owner named", "decision_sentence": "no decision sentence yet"}
OUTCOME_WORDS = {"accepted": "Accepted", "agreed-in-direction": "Agreed in direction",
                 "deferred": "Deferred", "declined": "Declined"}
BASIS_WORDS = {"vote": "a vote", "consensus-at-call": "consensus at the call",
               "async": "async, outside the call"}
ROLE_WORDS = {"contributor": "Contributor", "maintainer": "Maintainer",
              "committee-member": "Committee member", "agent": "Agent"}
STATUS_AFTER = {"accepted": "Accepted", "agreed-in-direction": "Proposed",
                "deferred": "Proposed", "declined": "Rejected"}
RECONCILE_WORDS = [
    ("accepted-without-log-row", "ADR marked accepted with no row in the decision log",
     "ADRs marked accepted with no row in the decision log"),
    ("accepted-date-not-in-minutes", "accepted ADR whose acceptance date is not in the minutes",
     "accepted ADRs whose acceptance date is not in the minutes"),
    ("log-row-without-merged-adr", "decision log row with no merged ADR",
     "decision log rows with no merged ADR"),
    ("duplicate-number", "ADR number used twice", "ADR numbers used twice"),
    ("provisional-number", "ADR number still provisional", "ADR numbers still provisional"),
    ("proposed-but-cited", "ADR still Proposed that the record relies on",
     "ADRs still Proposed that the record relies on"),
    ("status-unknown", "ADR whose status could not be read", "ADRs whose status could not be read"),
    ("no-deciding-body", "accepted ADR that names no deciding body",
     "accepted ADRs that name no deciding body"),
]
DATE_RX = re.compile(r"^\d{4}-\d{2}-\d{2}$")
SHA_RX = re.compile(r"^[0-9a-f]{7,40}$")
MAX_TEXT = 600
PRE_READ_MAX_BYTES = 100000
FIELD_KEYS = ("date", "decision", "canonical", "minutes", "status")

# Every sentence the script writes itself is here and nowhere else, so that
# `docket.sh --strings` can list them all and a test can fail on any sentence
# on a page that is neither one of these nor text taken from an item.
T = {
    "html_title": "Committee docket for {date}",
    "html_eyebrow": "Committee weekly call",
    "html_h1": "Docket for {date}",
    "items_one": "{n} item on the docket",
    "items_many": "{n} items on the docket",
    "summary": "{items}: {r} ready, {n} not ready, {h} on hold. Items that are not ready or on hold are listed and marked as not ready for this call.",
    "html_disagree_heading": "Where the record disagrees with itself",
    "md_disagree": "Where the record disagrees with itself:",
    "nothing": "Nothing to report.",
    "made_from": "Made from canon commit {canon} and community commit {community}: the exact versions of the code repository (canon) and of the committee's record (community) that this page was built from.",
    "finding_one": "{n} finding of kind \u201c{kind}\u201d",
    "finding_many": "{n} findings of kind \u201c{kind}\u201d",
    "split_wrap": "{line} ({parts})",
    "split_part": "{n} {words}",
    "md_title": "Committee docket for {date}",
    "md_header": "| Item | Decision asked | Type | Waiting | State | Raised by | Pre-read |",
    "md_sep": "| --- | --- | --- | --- | --- | --- | --- |",
    "no_sentence": "No decision sentence yet",
    "not_stated": "Not stated",
    "html_type_not_stated": "Type not stated",
    "none_yet": "None yet",
    "unknown": "unknown",
    "new": "New",
    "days_unknown": "Unknown (no label date)",
    "day_one": "{n} day",
    "day_many": "{n} days",
    "state_ready": "Ready",
    "state_hold_until": "On hold: {detail}",
    "state_hold_for": "On hold: waiting for {detail}",
    "state_not_ready": "Not ready: {reasons}",
    "html_chip_ready": "Ready",
    "html_chip_not_ready": "Not ready",
    "html_chip_on_hold": "On hold",
    "html_chip_not_for_call": "Not ready for this call",
    "html_chip_carried": "Carried over",
    "html_dt_waiting": "Waiting",
    "html_dt_state": "State",
    "html_role": "{role}",
    "html_dt_raised": "Raised by",
    "html_dt_preread": "Pre-read",
    "reason_draft": "draft",
    "reason_not_checked": "not checked: {check}",
    "deferred_until": "deferred until {date}",
    "carried": "Carried over from the call of {date}.",
    "prev_none": "Last call ({date}): no outcome recorded.",
    "prev_outcome": "Last outcome ({date}): {outcome}",
    "prev_line": "{prev_t}.",
    "prev_step": "next step: {step}",
    "prev_due": "was due back {date}",
    "prev_returns": "returns {date}",
    "preread_below": "Included below",
    "preread_missing": "{path} (not included on this page)",
    "html_preread_summary": "Read the pre-read",
    "md_preread_heading": "Pre-read for {ref}",
    "decided_heading": "Decided, record not yet written",
    "decided_line": "{outcome} at the call of {date}. Still to write: {missing}.",
    "missing_row": "the decision-log row",
    "missing_status": "the status line",
    "missing_join": "{a} and {b}",
    "html_left_heading": "Left the docket since last time",
    "md_left": "Left the docket since last time: {list}.",
    "md_left_item": "{ref} ({outcome})",
    "html_left_item": "{ref}: {outcome}",
    "md_note": "- **{ref}:** {text}",
    "html_decided_item": "{ref}: {text}",
    "md_row": "| {ref} | {asked} | {type} | {waiting} | {state} | {raised} | {pre} |",
    "md_bullet": "- {text}",
    "md_h2": "## {text}",
    "count_line": "{n} {words}",
    "log_row": "| {date} | {decision} | {canonical} | {minutes} | {status} |",
    "html_no_items": "No items carry the committee label.",
    "md_footer": "This page only lists. The chair decides which ready items the call takes.",
    "html_footer": "This page only lists. It ranks nothing and recommends nothing. The chair decides which ready items the call takes. Generated {date}.",
    # record drafts
    "min_title": "# Outcomes of the call on {date}",
    "min_lead": "Drafted from the docket and the outcomes recorded at the call. For the minutes-taker to check and hand over.",
    "min_read": "Each item gives the decision asked first and then the outcome. The outcome line is what the committee did. The decision asked is only what was put to it.",
    "min_fragment": "This block is a fragment of the minutes. Put it into the minutes; it is not a file to hand over at a path that exists.",
    "min_present": "Present: {n}.",
    "min_h": "## {ref}",
    "min_asked": "- Decision asked: {text}",
    "min_outcome": "- Outcome: {outcome}",
    "min_basis": "- Basis: {basis}",
    "min_present_item": "- Present: {n}",
    "min_step": "- Next step: {text}",
    "min_owner": "- Owner: {text}",
    "min_due": "- Due: {date}",
    "min_returns": "- Returns to the docket: {date}",
    "min_none": "- Outcome: no outcome recorded",
    "min_not_ready": "Not ready for this call: {refs}.",
    "log_title": "# Decision log rows",
    "log_lead": "These rows are drafts for a person to add in the same pull request that posts the minutes. Replace `ADR-XXXX` with the final number where it is not final.",
    "log_read": "In each row the Decision column is the decision that was asked at the call, in the item's own words. What the committee did is in the Status column, so a row whose Status says Declined records a decision that was asked and not taken.",
    "log_fragment": "This file holds rows only and is not the decision log. Do not hand it over as a file. The whole log with these rows added is decisions-README.merged.md, made with --log-file.",
    "log_header": "| Date | Decision | Canonical record | Minutes | Status |",
    "log_sep": "| --- | --- | --- | --- | --- |",
    "log_none": "No item was accepted or declined at this call.",
    "log_adr": "ADR {num}",
    "log_adr_unnumbered": "ADR-XXXX",
    "log_minutes_only": "These minutes (canonical operational record)",
    "log_mini": "Mini-PRD",
    "log_with_pr": "{name} ({ref})",
    "log_minutes_link": "[{slug}](../meetings/{slug}/notes.md)",
    "log_slug": "{date}-weekly",
    "log_status": "{word} {how}; objection window open until {date}",
    "log_accepted_call": "Accepted at the call",
    "log_declined_call": "Declined at the call",
    "log_accepted": "Accepted",
    "log_declined": "Declined",
    "how_vote": "by vote",
    "how_consensus": "by consensus",
    "how_async": "by async agreement",
    "st_title": "# Status lines",
    "st_lead": "The status line each document should now carry. Statuses follow the six-word list: Draft, Proposed, Accepted, Rejected, Superseded, Withdrawn.",
    "st_fragment": "Each line goes into its own document, at the document's Status line. This file is not a file to hand over at a path that exists.",
    "st_line": "- **{ref}** ({doc}): {text}",
    "st_none": "no ADR or mini-PRD status line for this type of item. Record the outcome in the minutes only.",
    "st_status": "Status: {status}, {date}. {after}",
    "st_accepted": "Add the minutes link as the decision record.",
    "st_agreed": "Stays Proposed. Still needed: {step}.",
    "st_deferred": "Stays Proposed. Return date {date}.",
    "st_declined": "Add the minutes link as the decision record.",
    "st_missing": "no outcome recorded, so no status change.",
    "doc_unnamed": "document not named",
    "leaves_accepted": "the log row and status line exist",
    "leaves_declined": "it is recorded as declined",
}
PLACEHOLDER = re.compile(r"\{[a-z_]+\}")


def t(key, **kw):
    return T[key].format(**kw)


def word_list():
    """The closed lists of words the pages draw on (a slot in a template may
    hold one of these and nothing else of the script's own)."""
    out = set()
    for d in (OUTCOME_WORDS, BASIS_WORDS, ROLE_WORDS, CHECK_WORDS):
        for v in d.values():
            out.update((v, v.lower()))
    out.update(c.replace("_", " ") for c in CHECKS)
    out.update(STATUS_AFTER.values())
    for _, one, many in RECONCILE_WORDS:
        out.update((one, many))
    out.update(w for _, w in NO_ROW_SPLIT)
    return sorted(out)


class Fail(Exception):
    """A fail-closed condition: reason on stderr, exit 1, nothing written."""


# ---------------------------------------------------------------- helpers

def parse_date(s):
    if not isinstance(s, str) or not DATE_RX.match(s):
        return None
    try:
        return datetime.date.fromisoformat(s)
    except ValueError:
        return None


def clean(v):
    """Item text is data: one line, no control characters, bounded."""
    if v is None:
        return None
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", str(v))
    s = re.sub(r"\s+", " ", s).strip()
    if len(s) > MAX_TEXT:
        s = s[:MAX_TEXT - 1].rstrip() + "\u2026"
    return s or None


def load_json(path, what):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except OSError as exc:
        raise Fail("cannot read %s (%s)" % (what, exc.strerror or exc))
    except ValueError as exc:
        raise Fail("%s is not valid JSON (%s)" % (what, exc))


def is_https(v):
    return bool(v) and re.match(r"^https://[^\s\"'<>]+$", v) is not None


def days_text(n):
    if n is None:
        return t("days_unknown")
    if n <= 0:
        return t("new")
    return t("day_one" if n == 1 else "day_many", n=n)


def long_date(d):
    return "%s %d %s %d" % (d.strftime("%A"), d.day, d.strftime("%B"), d.year)


def short_date(s):
    d = parse_date(s)
    return "%d %s %d" % (d.day, d.strftime("%B"), d.year) if d else (s or "")


def item_sort_key(row):
    ds = row.get("labelled_on")
    d = parse_date(ds)
    return (0 if d else 1, d.toordinal() if d else 0, str(row.get("kind") or ""),
            row.get("number") if isinstance(row.get("number"), int) else 0, row["ref"])


# --------------------------------------------------------------- gh path

def gh_json(args, what):
    try:
        p = subprocess.run(["gh"] + args, capture_output=True, text=True)
    except OSError as exc:
        raise Fail("cannot run gh for %s (%s)" % (what, exc.strerror or exc))
    if p.returncode != 0:
        raise Fail("gh failed reading %s: %s" % (what, (p.stderr or "").strip().splitlines()[-1:] or "no message"))
    out, dec, i, vals = p.stdout, json.JSONDecoder(), 0, []
    try:
        while i < len(out):
            while i < len(out) and out[i] in " \r\n\t":
                i += 1
            if i >= len(out):
                break
            v, i = dec.raw_decode(out, i)
            vals.append(v)
    except ValueError as exc:
        raise Fail("gh output for %s is not JSON (%s)" % (what, exc))
    if len(vals) == 1:
        return vals[0]
    merged = []
    for v in vals:
        merged.extend(v if isinstance(v, list) else [v])
    return merged


def items_from_gh(repo, label):
    """Read-only. Fields gh cannot know are left missing, never invented."""
    items = []
    prs = gh_json(["pr", "list", "--repo", repo, "--label", label, "--state", "open",
                   "--limit", "200", "--json", "number,title,isDraft"], "pull requests")
    issues = gh_json(["issue", "list", "--repo", repo, "--label", label, "--state", "open",
                      "--limit", "200", "--json", "number,title"], "issues")
    for kind, rows in (("pr", prs), ("issue", issues)):
        for r in rows or []:
            n = r.get("number")
            if not isinstance(n, int):
                continue
            events = gh_json(["api", "repos/%s/issues/%d/events?per_page=100" % (repo, n), "--paginate"],
                             "label events of %s %d" % (kind, n))
            when = None
            for ev in events or []:
                if ev.get("event") == "labeled" and (ev.get("label") or {}).get("name") == label:
                    c = (ev.get("created_at") or "")[:10]
                    if parse_date(c):
                        when = c
            items.append({
                "ref": ("PR %d" if kind == "pr" else "Issue %d") % n,
                "kind": kind, "number": n, "type": None,
                "decision_asked": None, "document": None, "raised_by": None,
                "labelled_on": when, "ready": {}, "pre_read": None, "on_hold_for": None,
                "draft": bool(r.get("isDraft")) if kind == "pr" else False,
                "title": clean(r.get("title")),
            })
    return items


# ----------------------------------------------------------------- build

def read_reconcile(path):
    rec = load_json(path, "reconcile.json")
    if not isinstance(rec, dict) or rec.get("schema") != RECONCILE_SCHEMA:
        raise Fail("reconcile.json is not a %s file" % RECONCILE_SCHEMA)
    counts = rec.get("counts")
    if not isinstance(counts, dict):
        counts = {}
        for f in rec.get("findings") or []:
            if isinstance(f, dict) and f.get("kind"):
                counts[f["kind"]] = counts.get(f["kind"], 0) + 1
    for k, v in counts.items():
        if not isinstance(v, int) or isinstance(v, bool) or v < 0:
            raise Fail("reconcile.json count for %r is not a whole number" % k)
    commits = rec.get("record") if isinstance(rec.get("record"), dict) else {}
    details = rec.get("detail_counts")
    details = {k: v for k, v in details.items()
               if isinstance(v, int) and not isinstance(v, bool) and v > 0} if isinstance(details, dict) else {}
    return counts, commits, details


# How an accepted ADR with no log row splits by date (reconcile.json
# `detail_counts`, keyed `kind:detail_code`). Stated, never weighed.
NO_ROW_SPLIT = [
    ("accepted-without-log-row:no-row", "accepted since the log began"),
    ("accepted-without-log-row:predates-log", "accepted before the log began"),
    ("accepted-without-log-row:no-date", "with no acceptance date in the file"),
]


def reconcile_lines(counts, details=None):
    known = [k for k, _, _ in RECONCILE_WORDS]
    details = details or {}
    lines = []
    for kind, one, many in RECONCILE_WORDS:
        n = counts.get(kind, 0)
        if n:
            line = t("count_line", n=n, words=one if n == 1 else many)
            if kind == "accepted-without-log-row":
                parts = [t("split_part", n=details[k], words=words) for k, words in NO_ROW_SPLIT if details.get(k)]
                if parts and sum(details.get(k, 0) for k, _ in NO_ROW_SPLIT) == n:
                    line = t("split_wrap", line=line, parts=", ".join(parts))
            lines.append(line)
    for kind in sorted(k for k in counts if k not in known):
        if counts[kind]:
            lines.append(t("finding_one" if counts[kind] == 1 else "finding_many", n=counts[kind], kind=kind))
    return lines


def read_items(args):
    if "items" in args:
        data = load_json(args["items"], "items.json")
        if not isinstance(data, dict) or not isinstance(data.get("items"), list):
            raise Fail("items.json must be an object with an \"items\" list")
        return data["items"]
    return items_from_gh(args["items-from-gh"], args.get("label") or "committee")


def read_previous(args):
    prev_rows, prev_date, prev_decided, prev_left = {}, None, {}, set()
    if args.get("previous"):
        d = load_json(args["previous"], "previous docket.json")
        if not isinstance(d, dict) or d.get("schema") != DOCKET_SCHEMA or not isinstance(d.get("rows"), list):
            raise Fail("previous docket.json is not a %s file" % DOCKET_SCHEMA)
        prev_date = d.get("call_date")
        for r in d["rows"]:
            if isinstance(r, dict) and r.get("ref"):
                prev_rows[r["ref"]] = r
        for r in d.get("decided") or []:
            if isinstance(r, dict) and r.get("ref") and r.get("outcome") in ("accepted", "declined"):
                prev_decided[r["ref"]] = r
        prev_left = {r.get("ref") for r in d.get("left") or [] if isinstance(r, dict)}
    prev_out, out_date = {}, None
    if args.get("previous-outcomes"):
        o = load_json(args["previous-outcomes"], "previous outcomes.json")
        if not isinstance(o, dict) or not isinstance(o.get("outcomes"), list):
            raise Fail("previous outcomes.json must have an \"outcomes\" list")
        out_date = o.get("call_date")
        for x in o["outcomes"]:
            if isinstance(x, dict) and x.get("ref") and x.get("outcome") in OUTCOMES:
                prev_out[x["ref"]] = dict(x, call_date=out_date)
    return prev_rows, prev_date, prev_out, out_date, bool(args.get("previous-outcomes")), prev_decided, prev_left


def make_row(it, today, call, prev_rows, prev_date, prev_out, out_date, outcomes_given):
    ref = clean(it.get("ref"))
    if not ref:
        raise Fail("an item has no \"ref\"")
    decision = clean(it.get("decision_asked"))
    ready = it.get("ready") if isinstance(it.get("ready"), dict) else {}
    reasons = []
    if it.get("draft"):
        reasons.append(t("reason_draft"))
    for c in CHECKS:
        v = ready.get(c)
        if c == "decision_sentence" and not decision:
            reasons.append(CHECK_WORDS[c])
        elif v is False:
            reasons.append(CHECK_WORDS[c])
        elif v is not True and not (c == "decision_sentence" and not decision):
            reasons.append(t("reason_not_checked", check=c.replace("_", " ")))
    labelled = it.get("labelled_on")
    d = parse_date(labelled)
    waiting = max((today - d).days, 0) if d else None
    raised = it.get("raised_by") if it.get("raised_by") in ROLES else None

    pv = prev_out.get(ref)
    carried = None
    if ref in prev_rows:
        carried = prev_rows[ref].get("carried_from") or prev_date
    elif pv:
        carried = out_date
    previous_outcome = None
    if pv:
        previous_outcome = {k: pv.get(k) for k in
                            ("call_date", "outcome", "basis", "next_step", "owner_role", "due", "return_date")}
    elif outcomes_given and ref in prev_rows and prev_rows[ref].get("state") == "ready":
        previous_outcome = {"call_date": prev_date, "outcome": None}  # ready, but no outcome was recorded
    hold = clean(it.get("on_hold_for"))
    due_back = False
    if previous_outcome and previous_outcome.get("outcome") == "deferred":
        rd = parse_date(previous_outcome.get("return_date"))
        if rd and rd > call:
            hold = hold or t("deferred_until", date=short_date(previous_outcome["return_date"]))
        elif rd:
            due_back = True
    if hold:
        state = "on-hold"
    elif reasons:
        state = "not-ready"
    else:
        state = "ready"
    row = {
        "ref": ref, "kind": it.get("kind") if it.get("kind") in ("pr", "issue") else None,
        "number": it.get("number") if isinstance(it.get("number"), int) else None,
        "type": clean(it.get("type")), "decision_asked": decision,
        "document": clean(it.get("document")), "raised_by": raised,
        "labelled_on": labelled if d else None, "waiting_days": waiting,
        "state": state, "state_detail": hold if state == "on-hold" else (reasons if state == "not-ready" else []),
        "tabled": state == "ready", "pre_read": clean(it.get("pre_read")),
        "carried_from": carried, "previous_outcome": previous_outcome, "due_back": due_back,
    }
    if it.get("title"):
        row["title"] = clean(it.get("title"))
    return row


DEFERRED_PREFIX = PLACEHOLDER.split(T["deferred_until"])[0]


def state_label(row):
    if row["state"] == "ready":
        return t("state_ready")
    if row["state"] == "on-hold":
        detail = row["state_detail"]
        if detail.startswith(DEFERRED_PREFIX):
            return t("state_hold_until", detail=detail)
        return t("state_hold_for", detail=detail)
    return t("state_not_ready", reasons="; ".join(row["state_detail"]))


def previous_text(row):
    po = row.get("previous_outcome")
    if not po:
        return None
    if po.get("outcome") is None:
        return t("prev_none", date=short_date(po.get("call_date")))
    bits = [t("prev_outcome", date=short_date(po.get("call_date")), outcome=OUTCOME_WORDS[po["outcome"]])]
    if po.get("next_step"):
        bits.append(t("prev_step", step=clean(po["next_step"])))
    if po.get("return_date"):
        bits.append(t("prev_due" if row.get("due_back") else "prev_returns", date=short_date(po["return_date"])))
    return t("prev_line", prev_t="; ".join(bits))


def missing_text(words):
    return t("missing_join", a=words[0], b=words[1]) if len(words) == 2 else words[0]


def decided_text(x):
    return t("decided_line", outcome=OUTCOME_WORDS[x["outcome"]], date=short_date(x.get("call_date")),
             missing=missing_text(x["missing"]))


def preread_text(x):
    pr = x["pre_read"]
    if not pr:
        return t("none_yet")
    if x.get("pre_read_included"):
        return t("preread_below")
    if is_https(pr):
        return pr
    return t("preread_missing", path=pr)


def load_pre_reads(rows, base):
    """Put each readable pre-read's text beside its item. A path that leaves
    BASE is refused. A file that is missing, too large or not text is simply
    not included: its path is then shown as plain text."""
    base_real = os.path.realpath(base)
    if not os.path.isdir(base_real):
        raise Fail("the pre-read folder %s is not a folder" % base)
    texts = {}
    for x in rows:
        x["pre_read_included"] = None
        pr = x.get("pre_read")
        if not pr or is_https(pr):
            continue
        full = os.path.realpath(os.path.join(base_real, pr))
        try:
            inside = os.path.commonpath([full, base_real]) == base_real
        except ValueError:
            inside = False
        if not inside:
            raise Fail("pre-read path %s for %s leaves the pre-read folder; refused" % (pr, x["ref"]))
        text = None
        try:
            with open(full, "rb") as fh:
                data = fh.read(PRE_READ_MAX_BYTES + 1)
            if len(data) <= PRE_READ_MAX_BYTES and b"\x00" not in data:
                text = data.decode("utf-8")
        except (OSError, ValueError):
            text = None
        if text is not None:
            text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", text.replace("\r\n", "\n").replace("\r", "\n")).strip()
        x["pre_read_included"] = bool(text)
        if text:
            texts[x["ref"]] = text
    return texts


# --------------------------------------------------------------- outputs

def esc(s):
    return html.escape("" if s is None else str(s), quote=True)


def md_esc(s):
    s = re.sub(r"[\\|`*_\[\]<>#]", lambda m: "\\" + m.group(0), s or "")
    return s


def md_fence(text):
    longest = max([len(m) for m in re.findall(r"`+", text)] + [2])
    return "`" * (longest + 1)


def summary_counts(rows):
    r = sum(1 for x in rows if x["state"] == "ready")
    n = sum(1 for x in rows if x["state"] == "not-ready")
    h = sum(1 for x in rows if x["state"] == "on-hold")
    return r, n, h


def items_text(n):
    return t("items_one" if n == 1 else "items_many", n=n)


def pins(doc):
    return ((doc["record"].get("canon_commit") or t("unknown"))[:9],
            (doc["record"].get("community_commit") or t("unknown"))[:9])


def build_md(doc, pre):
    call = parse_date(doc["call_date"])
    L = [t("md_title", date=long_date(call)), "", t("md_disagree"), ""]
    lines = doc["reconcile_lines"]
    L += [t("md_bullet", text=md_esc(x)) for x in lines] if lines else [t("md_bullet", text=t("nothing"))]
    L.append("")
    canon, community = pins(doc)
    L += [t("made_from", canon=canon, community=community), ""]
    r, n, h = summary_counts(doc["rows"])
    L += [t("summary", items=items_text(len(doc["rows"])), r=r, n=n, h=h), ""]
    L.append(T["md_header"])
    L.append(T["md_sep"])
    for x in doc["rows"]:
        L.append(t("md_row", ref=md_esc(x["ref"]), asked=md_esc(x["decision_asked"] or t("no_sentence")),
                   type=md_esc(x["type"] or t("not_stated")), waiting=days_text(x["waiting_days"]),
                   state=md_esc(state_label(x)), raised=ROLE_WORDS.get(x["raised_by"], t("not_stated")),
                   pre=md_esc(preread_text(x))))
    L.append("")
    for x in doc["rows"]:
        extra = []
        if x["carried_from"]:
            extra.append(t("carried", date=short_date(x["carried_from"])))
        pt = previous_text(x)
        if pt:
            extra.append(pt)
        if extra:
            L.append(t("md_note", ref=md_esc(x["ref"]), text=md_esc(" ".join(extra))))
    if any(x["carried_from"] or previous_text(x) for x in doc["rows"]):
        L.append("")
    if doc["decided"]:
        L += [t("md_h2", text=t("decided_heading")), ""]
        for x in doc["decided"]:
            L.append(t("md_note", ref=md_esc(x["ref"]), text=md_esc(decided_text(x))))
        L.append("")
    if doc["left"]:
        L.append(t("md_left", list="; ".join(
            t("md_left_item", ref=md_esc(x["ref"]), outcome=OUTCOME_WORDS[x["outcome"]].lower()) for x in doc["left"])))
        L.append("")
    for x in doc["rows"]:
        if x["ref"] in pre:
            fence = md_fence(pre[x["ref"]])
            L += [t("md_h2", text=md_esc(t("md_preread_heading", ref=x["ref"]))), "", fence, pre[x["ref"]], fence, ""]
    L.append(t("md_footer"))
    return "\n".join(L) + "\n"


CSS = """
:root{
  --paper:#eef1f5; --surface:#ffffff; --surface-2:#f5f7fa;
  --ink:#181d27; --ink-soft:#525c6b; --ink-faint:#5f6978;
  --line:#d8dee7; --accent:#38468f;
  --ok:#1f7a46; --ok-bg:#e4f2e9; --ok-line:#bfe0cd;
  --warn:#8a5a0c; --warn-bg:#faf0dc; --warn-line:#ecd3a1;
  --info:#345a86; --info-bg:#e7eef7; --info-line:#c3d5ea;
  --shadow:0 1px 2px rgba(20,30,50,.06),0 8px 24px rgba(20,30,50,.06);
  --serif:"Iowan Old Style","Palatino Linotype",Palatino,Georgia,"Times New Roman",serif;
  --sans:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;
}
@media (prefers-color-scheme:dark){
  :root{
    --paper:#0f131a; --surface:#171c25; --surface-2:#1d232e;
    --ink:#e8ecf3; --ink-soft:#aab4c2; --ink-faint:#9aa5b4;
    --line:#2b323d; --accent:#aeb9ee;
    --ok:#5cc487; --ok-bg:#16281e; --ok-line:#265238;
    --warn:#e0aa53; --warn-bg:#2b2213; --warn-line:#574321;
    --info:#8fb4e0; --info-bg:#152130; --info-line:#274058;
    --shadow:0 1px 2px rgba(0,0,0,.4),0 10px 30px rgba(0,0,0,.35);
  }
}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0; background:var(--paper); color:var(--ink); font-family:var(--sans);
  font-size:19px; line-height:1.55; -webkit-font-smoothing:antialiased}
.wrap{max-width:980px; margin:0 auto; padding:32px 18px 64px}
.card{background:var(--surface); border:1px solid var(--line); border-radius:14px; box-shadow:var(--shadow)}
.eyebrow{font-size:13px; letter-spacing:.09em; text-transform:uppercase; color:var(--ink-faint); font-weight:700; margin:0 0 8px}
header.card{padding:26px 26px 22px; margin-bottom:16px; border-left:6px solid var(--accent)}
h1{font-family:var(--serif); font-weight:600; font-size:2em; line-height:1.15; margin:0 0 10px; overflow-wrap:anywhere}
h2{font-size:1.05em; margin:18px 0 6px}
.lede{margin:0; color:var(--ink-soft)}
.found{padding:18px 26px; margin-bottom:16px}
.found h2{margin-top:0}
.found ul{margin:6px 0 0; padding-left:1.2em}
.found li{margin:3px 0}
.tally{margin:0 0 14px; color:var(--ink-soft); font-weight:600}
.items{list-style:none; margin:0; padding:0; display:grid; gap:14px}
.item{padding:20px 22px; border-left:6px solid var(--line)}
.item.s-ready{border-left-color:var(--ok)}
.item.s-not-ready,.item.s-on-hold{border-left-color:var(--warn)}
.top{display:flex; flex-wrap:wrap; gap:8px 12px; align-items:center; margin-bottom:8px}
.ref{font-weight:700; font-size:1.05em}
.chip{display:inline-block; font-size:.78em; font-weight:700; border-radius:999px; padding:2px 12px; border:1px solid var(--line); color:var(--ink-soft); background:var(--surface-2)}
.chip.ok{color:var(--ok); background:var(--ok-bg); border-color:var(--ok-line)}
.chip.warn{color:var(--warn); background:var(--warn-bg); border-color:var(--warn-line)}
.chip.info{color:var(--info); background:var(--info-bg); border-color:var(--info-line)}
.ask{font-family:var(--serif); font-size:1.3em; line-height:1.3; margin:0 0 12px; overflow-wrap:anywhere}
.ask.none{color:var(--ink-faint); font-style:italic}
dl.meta{display:grid; grid-template-columns:max-content 1fr; gap:4px 16px; margin:0; font-size:.92em}
dl.meta dt{color:var(--ink-faint); font-weight:600}
dl.meta dd{margin:0; overflow-wrap:anywhere}
.note{margin:10px 0 0; padding:8px 12px; border-radius:8px; background:var(--info-bg); border:1px solid var(--info-line); font-size:.9em}
a{color:var(--accent)}
details.pre{margin:10px 0 0}
details.pre summary{cursor:pointer;font-weight:600}
pre.pre-text{white-space:pre-wrap;overflow-wrap:anywhere;font-family:var(--sans);font-size:.88em;margin:8px 0 0;padding:12px;border-radius:8px;background:var(--surface-2);border:1px solid var(--line)}
footer{margin-top:20px; color:var(--ink-faint); font-size:.85em}
@media (min-width:1400px){ body{font-size:23px} .wrap{max-width:1180px} }
@media (max-width:480px){
  body{font-size:18px} .wrap{padding:14px 10px 40px}
  header.card{padding:18px 16px} .found{padding:14px 16px} .item{padding:16px 14px}
  dl.meta{grid-template-columns:1fr; gap:0} dl.meta dt{margin-top:6px}
}
@media print{
  body{background:#fff; color:#000; font-size:12pt} .wrap{max-width:none; padding:0}
  .card{box-shadow:none; break-inside:avoid} .item{break-inside:avoid}
}
"""


def build_html(doc, pre):
    call = parse_date(doc["call_date"])
    r, n, h = summary_counts(doc["rows"])
    o = ["<!DOCTYPE html>", '<html lang="en"><head><meta charset="utf-8">',
         '<meta name="viewport" content="width=device-width, initial-scale=1">',
         "<title>%s</title><style>%s</style></head><body><main class=\"wrap\">"
         % (esc(t("html_title", date=long_date(call))), CSS)]
    o.append('<header class="card"><p class="html_eyebrow">%s</p><h1>%s</h1>'
             % (esc(t("html_eyebrow")), esc(t("html_h1", date=long_date(call)))))
    o.append('<p class="lede">%s</p></header>'
             % esc(t("summary", items=items_text(len(doc["rows"])), r=r, n=n, h=h)))
    o.append('<section class="card found"><h2>%s</h2>' % esc(t("html_disagree_heading")))
    lines = doc["reconcile_lines"]
    if lines:
        o.append("<ul>" + "".join("<li>%s</li>" % esc(x) for x in lines) + "</ul>")
    else:
        o.append("<p class=\"lede\">%s</p>" % esc(t("nothing")))
    canon, community = pins(doc)
    o.append('<p class="lede" style="margin-top:8px;font-size:.85em">%s</p></section>'
             % esc(t("made_from", canon=canon, community=community)))
    if doc["rows"]:
        o.append('<ol class="items">')
    for x in doc["rows"]:
        chip = {"ready": ("ok", t("html_chip_ready")), "not-ready": ("warn", t("html_chip_not_ready")),
                "on-hold": ("warn", t("html_chip_on_hold"))}[x["state"]]
        o.append('<li class="card item s-%s"><div class="top"><span class="ref">%s</span>'
                 '<span class="chip">%s</span><span class="chip %s">%s</span>%s%s</div>'
                 % (x["state"], esc(x["ref"]), esc(x["type"] or t("html_type_not_stated")), chip[0], chip[1],
                    "" if x["tabled"] else '<span class="chip warn">%s</span>' % esc(t("html_chip_not_for_call")),
                    '<span class="chip info">%s</span>' % esc(t("html_chip_carried")) if x["carried_from"] else ""))
        if x["decision_asked"]:
            o.append('<p class="ask">%s</p>' % esc(x["decision_asked"]))
        else:
            o.append('<p class="ask none">%s</p>' % esc(t("no_sentence")))
        o.append('<dl class="meta"><dt>%s</dt><dd>%s</dd>' % (esc(t("html_dt_waiting")), esc(days_text(x["waiting_days"]))))
        o.append("<dt>%s</dt><dd>%s</dd>" % (esc(t("html_dt_state")), esc(state_label(x))))
        o.append("<dt>%s</dt><dd>%s</dd>" % (esc(t("html_dt_raised")), esc(
            t("html_role", role=ROLE_WORDS[x["raised_by"]]) if x["raised_by"] in ROLE_WORDS else t("not_stated"))))
        pr = x["pre_read"]
        if pr and is_https(pr) and not x.get("pre_read_included"):
            cell = '<a href="%s" rel="noopener">%s</a>' % (esc(pr), esc(pr))
        else:
            cell = esc(preread_text(x))
        o.append("<dt>%s</dt><dd>%s</dd></dl>" % (esc(t("html_dt_preread")), cell))
        notes = []
        if x["carried_from"]:
            notes.append(t("carried", date=short_date(x["carried_from"])))
        pt = previous_text(x)
        if pt:
            notes.append(pt)
        if notes:
            o.append('<p class="note">%s</p>' % esc(" ".join(notes)))
        if x["ref"] in pre:
            o.append('<details class="pre"><summary>%s</summary><pre class="pre-text">%s</pre></details>'
                     % (esc(t("html_preread_summary")), esc(pre[x["ref"]])))
        o.append("</li>")
    if doc["rows"]:
        o.append("</ol>")
    else:
        o.append('<section class="card found"><p class="lede">%s</p></section>' % esc(t("html_no_items")))
    if doc["decided"]:
        o.append('<section class="card found"><h2>%s</h2><ul>%s</ul></section>' % (
            esc(t("decided_heading")),
            "".join("<li>%s</li>" % esc(t("html_decided_item", ref=x["ref"], text=decided_text(x))) for x in doc["decided"])))
    if doc["left"]:
        o.append('<section class="card found"><h2>%s</h2><ul>%s</ul></section>'
                 % (esc(t("html_left_heading")), "".join(
                     "<li>%s</li>" % esc(t("html_left_item", ref=x["ref"], outcome=OUTCOME_WORDS[x["outcome"]].lower()))
                     for x in doc["left"])))
    o.append("<footer>%s</footer>" % esc(t("html_footer", date=doc["generated_at"][:10])))
    o.append("</main></body></html>")
    return "\n".join(o) + "\n"


def decided_entry(ref, po, src):
    """An accepted or declined item whose record is not yet written."""
    missing = [t("missing_row")] + ([t("missing_status")] if carries_status(src) else [])
    return {"ref": ref, "outcome": po["outcome"], "call_date": po.get("call_date"),
            "decision_asked": clean(src.get("decision_asked")), "type": clean(src.get("type")),
            "document": clean(src.get("document")), "missing": missing}


def cmd_build(args):
    for k in ("reconcile", "call-date", "out"):
        if not args.get(k):
            raise SystemExit(usage_error("build needs --%s" % k))
    if bool(args.get("items")) == bool(args.get("items-from-gh")):
        raise SystemExit(usage_error("build needs exactly one of --items or --items-from-gh"))
    call = parse_date(args["call-date"])
    if not call:
        raise Fail("--call-date must be YYYY-MM-DD")
    today = parse_date(args["today"]) if args.get("today") else datetime.date.today()
    if not today:
        raise Fail("--today must be YYYY-MM-DD")
    counts, commits, details = read_reconcile(args["reconcile"])
    items = read_items(args)
    prev_rows, prev_date, prev_out, out_date, outcomes_given, prev_decided, prev_left = read_previous(args)
    recorded = [r.strip() for r in (args.get("recorded") or "").split(",") if r.strip()]
    # accepted or declined and not yet written into the record: last call's
    # outcomes, plus what earlier dockets already carried
    pending = {ref: pv for ref, pv in prev_decided.items() if ref not in prev_left}
    for ref, pv in prev_out.items():
        if pv["outcome"] in ("accepted", "declined") and ref not in prev_left:
            pending[ref] = pv
    for ref in recorded:
        if ref not in pending:
            raise Fail("--recorded names %s, which is not waiting for its record" % ref)
    rows, left, decided, seen, made = [], [], [], set(), {}
    for it in items:
        if not isinstance(it, dict):
            raise Fail("an entry in items is not an object")
        row = make_row(it, today, call, prev_rows, prev_date, prev_out, out_date, outcomes_given)
        if row["ref"] in seen:
            raise Fail("item %s appears twice" % row["ref"])
        seen.add(row["ref"])
        made[row["ref"]] = row
        if row["ref"] in pending:
            continue
        rows.append(row)
    for ref, pv in pending.items():
        if ref in recorded:
            left.append({"ref": ref, "outcome": pv["outcome"], "call_date": pv.get("call_date")})
        else:
            decided.append(decided_entry(ref, pv, made.get(ref) or prev_rows.get(ref) or pv))
    rows.sort(key=item_sort_key)
    left.sort(key=lambda x: x["ref"])
    decided.sort(key=lambda x: x["ref"])
    base = args.get("pre-reads") or (os.path.dirname(os.path.abspath(args["items"])) if args.get("items") else os.getcwd())
    pre = load_pre_reads(rows, base)
    doc = {"schema": DOCKET_SCHEMA, "call_date": args["call-date"],
           "generated_at": today.isoformat() + "T00:00:00Z",
           "record": {"canon_commit": commits.get("canon_commit") if SHA_RX.match(str(commits.get("canon_commit"))) else None,
                      "community_commit": commits.get("community_commit") if SHA_RX.match(str(commits.get("community_commit"))) else None},
           "reconcile": dict(sorted(counts.items())), "rows": rows, "decided": decided, "left": left}
    doc["reconcile_lines"] = reconcile_lines(counts, details)
    doc["record"] = {k: (v or "unknown") for k, v in doc["record"].items()}
    md, page = build_md(doc, pre), build_html(doc, pre)
    out = args["out"]
    os.makedirs(out, exist_ok=True)
    stored = {k: v for k, v in doc.items() if k != "reconcile_lines"}
    with open(os.path.join(out, "docket.json"), "w", encoding="utf-8") as fh:
        json.dump(stored, fh, indent=2, sort_keys=False, ensure_ascii=False)
        fh.write("\n")
    with open(os.path.join(out, "docket.md"), "w", encoding="utf-8") as fh:
        fh.write(md)
    with open(os.path.join(out, "docket.html"), "w", encoding="utf-8") as fh:
        fh.write(page)
    print("docket: %d item(s) for %s written to %s" % (len(rows), args["call-date"], out))
    return 0


# ---------------------------------------------------------------- record

def validate_outcomes(docket, oc):
    errs = []
    if not isinstance(docket, dict) or docket.get("schema") != DOCKET_SCHEMA or not isinstance(docket.get("rows"), list):
        errs.append("docket.json is not a %s file" % DOCKET_SCHEMA)
        return errs
    if not isinstance(oc, dict):
        return ["outcomes.json must be an object"]
    if oc.get("call_date") != docket.get("call_date"):
        errs.append("outcomes call_date %r does not match the docket's %r" % (oc.get("call_date"), docket.get("call_date")))
    p = oc.get("present")
    if not isinstance(p, int) or isinstance(p, bool) or p < 0:
        errs.append("\"present\" must be a whole number (how many were present)")
    lst = oc.get("outcomes")
    if not isinstance(lst, list):
        errs.append("\"outcomes\" must be a list")
        return errs
    call = parse_date(docket.get("call_date"))
    on_docket = {r.get("ref") for r in docket["rows"] if isinstance(r, dict)}
    seen = set()
    for i, x in enumerate(lst):
        if not isinstance(x, dict):
            errs.append("outcome %d is not an object" % (i + 1))
            continue
        ref = x.get("ref")
        tag = "%s" % ref if ref else "outcome %d" % (i + 1)
        if not ref:
            errs.append("%s: missing ref" % tag)
        elif ref not in on_docket:
            errs.append("%s: not on the docket" % tag)
        elif ref in seen:
            errs.append("%s: more than one outcome recorded" % tag)
        seen.add(ref)
        if x.get("outcome") not in OUTCOMES:
            errs.append("%s: outcome %r is not one of %s" % (tag, x.get("outcome"), ", ".join(OUTCOMES)))
        if x.get("basis") not in BASES:
            errs.append("%s: basis %r is not one of %s" % (tag, x.get("basis"), ", ".join(BASES)))
        if not clean(x.get("next_step")):
            errs.append("%s: no next step" % tag)
        if not clean(x.get("owner_role")):
            errs.append("%s: no owner role" % tag)
        if not parse_date(x.get("due")):
            errs.append("%s: due date missing or not YYYY-MM-DD" % tag)
        rd = x.get("return_date")
        if x.get("outcome") == "deferred" and not rd:
            errs.append("%s: a deferred item needs a return date" % tag)
        elif rd:
            d = parse_date(rd)
            if not d:
                errs.append("%s: return date is not YYYY-MM-DD" % tag)
            elif call and d < call:
                errs.append("%s: return date is before the call" % tag)
    return errs


def carries_status(row):
    """Only an ADR or a mini-PRD carries a status line."""
    return bool(re.search(r"adr|mini-?prd", "%s %s" % (row.get("type") or "", row.get("document") or ""), re.I))


# The decision log is read the way pull-record.sh reads it: a pipe table whose
# header row starts with "Date" and names a "Decision" column; each column is
# named by the start of its header cell.

def split_row(line):
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", s)]


def log_header_map(cells):
    low = [c.lower().strip("* ") for c in cells]
    m = {}
    for i, c in enumerate(low):
        for k in FIELD_KEYS:
            if c.startswith(k) and k not in m.values():
                m[i] = k
                break
    return m


def log_is_header(cells):
    low = [c.lower().strip("* ") for c in cells]
    return bool(low) and low[0].startswith("date") and any(c.startswith("decision") for c in low)


def is_separator(line):
    return re.fullmatch(r"\s*\|[\s:|-]*-[\s:|-]*", line.rstrip("\r")) is not None


def merge_log(raw, new_cells):
    """The decision log, byte for byte, with the new rows added directly after
    the last row of its decision table. new_cells: one dict per row, keyed by
    FIELD_KEYS. Raises Fail, naming the reason, when it cannot do that safely."""
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Fail("the decision log is not valid UTF-8; no merged file written")
    lines = text.split("\n")
    hdr = None
    for i, l in enumerate(lines):
        if l.lstrip().startswith("|"):
            cells = split_row(l)
            if log_is_header(cells):
                hdr = (i, cells)
    if hdr is None:
        raise Fail("the decision log has no table whose header names the decision columns "
                   "(Date, Decision, ...); no merged file written")
    i, cells = hdr
    mapping = log_header_map(cells)
    order = [mapping.get(k) for k in range(len(cells))]
    if len(cells) != len(FIELD_KEYS) or sorted(o or "" for o in order) != sorted(FIELD_KEYS):
        raise Fail("the decision table has %d columns and the new rows have 5 (date, decision, canonical record, "
                   "minutes, status), so they do not fit; no merged file written" % len(cells))
    if i + 1 >= len(lines) or not is_separator(lines[i + 1]):
        raise Fail("the decision table has no separator line under its header; no merged file written")
    # The last row of the table is the last line, before anything that is not
    # part of it, whose first cell is a date (the way the pull step finds
    # rows). A line of text, or a new table's header, ends the table.
    last = i + 1
    j = i + 2
    while j < len(lines):
        ln = lines[j]
        if not ln.strip():
            j += 1
            continue
        if not ln.lstrip().startswith("|"):
            break
        if j + 1 < len(lines) and is_separator(lines[j + 1]):
            break
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", split_row(ln)[0]):
            last = j
        j += 1
    cr = "\r" if lines[last].endswith("\r") else ""
    added = ["| " + " | ".join(c[k] for k in order) + " |" + cr for c in new_cells]
    return "\n".join(lines[:last + 1] + added + lines[last + 1:]).encode("utf-8")


def cmd_record(args):
    for k in ("docket", "outcomes", "out"):
        if not args.get(k):
            raise SystemExit(usage_error("record needs --%s" % k))
    docket = load_json(args["docket"], "docket.json")
    oc = load_json(args["outcomes"], "outcomes.json")
    errs = validate_outcomes(docket, oc)
    if errs:
        for e in errs:
            sys.stderr.write("docket: %s\n" % e)
        raise Fail("outcomes.json is invalid (%d problem%s); nothing written" % (len(errs), "" if len(errs) == 1 else "s"))
    rows = {r["ref"]: r for r in docket["rows"]}
    by = {x["ref"]: x for x in oc["outcomes"]}
    call = docket["call_date"]
    present = oc["present"]
    missing = [r for r in docket["rows"] if r["tabled"] is True and r["ref"] not in by] if all(
        "tabled" in r for r in docket["rows"]) else [r for r in docket["rows"] if r.get("state") == "ready" and r["ref"] not in by]

    # minutes-outcomes.md
    M = [t("min_title", date=short_date(call)), "", t("min_lead"), "", t("min_read"), "", t("min_fragment"), "",
         t("min_present", n=present), ""]
    for x in oc["outcomes"]:
        r = rows[x["ref"]]
        M += [t("min_h", ref=md_esc(x["ref"])), "",
              t("min_asked", text=md_esc(r.get("decision_asked") or t("no_sentence"))),
              t("min_outcome", outcome=OUTCOME_WORDS[x["outcome"]]),
              t("min_basis", basis=BASIS_WORDS[x["basis"]]),
              t("min_present_item", n=present),
              t("min_step", text=md_esc(clean(x["next_step"]))),
              t("min_owner", text=md_esc(clean(x["owner_role"]))),
              t("min_due", date=x["due"])]
        if x.get("return_date"):
            M.append(t("min_returns", date=x["return_date"]))
        M.append("")
    for r in missing:
        M += [t("min_h", ref=md_esc(r["ref"])), "",
              t("min_asked", text=md_esc(r.get("decision_asked") or t("no_sentence"))),
              T["min_none"], ""]
    not_for_call = [r for r in docket["rows"] if r["ref"] not in by and r not in missing]
    if not_for_call:
        M += [t("min_not_ready", refs="; ".join(md_esc(r["ref"]) for r in not_for_call)), ""]

    # decision-log-rows.md (rows only) and the new rows as cells
    D = [T["log_title"], "", T["log_lead"], "", T["log_read"], "", T["log_fragment"], "",
         T["log_header"], T["log_sep"]]
    new_cells = []
    cd = parse_date(call)
    window = (cd + datetime.timedelta(days=7)).isoformat()
    how = {"vote": t("how_vote"), "consensus-at-call": t("how_consensus"), "async": t("how_async")}
    for x in oc["outcomes"]:
        if x["outcome"] not in ("accepted", "declined"):
            continue
        r = rows[x["ref"]]
        if carries_status(r):
            doc_path = r.get("document") or ""
            mnum = re.search(r"adr[-/ ]*(\d{4})", doc_path, re.I) or re.search(r"\bADR[ -](\d{4})\b", r.get("decision_asked") or "")
            name = t("log_adr", num=mnum.group(1)) if mnum else (
                t("log_adr_unnumbered") if re.search(r"adr", "%s %s" % (r.get("type") or "", doc_path), re.I)
                else (doc_path or t("log_mini")))
            canon = t("log_with_pr", name=name, ref=r["ref"]) if r.get("kind") == "pr" else name
        else:
            canon = t("log_minutes_only")
        slug = t("log_slug", date=call)
        minutes = t("log_minutes_link", slug=slug)
        word = (t("log_accepted_call") if x["outcome"] == "accepted" and x["basis"] != "async" else
                t("log_declined_call") if x["basis"] != "async" and x["outcome"] == "declined" else
                t("log_accepted") if x["outcome"] == "accepted" else t("log_declined"))
        cells = {"date": call, "decision": md_esc(r.get("decision_asked") or t("no_sentence")),
                 "canonical": md_esc(canon), "minutes": minutes,
                 "status": t("log_status", word=word, how=how[x["basis"]], date=window)}
        new_cells.append(cells)
        D.append(t("log_row", **cells))
    if not new_cells:
        D += ["", T["log_none"]]
    D.append("")

    merged = None
    if args.get("log-file"):
        try:
            with open(args["log-file"], "rb") as fh:
                raw = fh.read()
        except OSError as exc:
            raise Fail("cannot read the decision log (%s)" % (exc.strerror or exc))
        if new_cells:
            merged = merge_log(raw, new_cells)

    # status-lines.md
    S = [T["st_title"], "", T["st_lead"], "", T["st_fragment"], ""]
    for x in oc["outcomes"]:
        r = rows[x["ref"]]
        st = STATUS_AFTER[x["outcome"]]
        docname = md_esc(r.get("document") or t("doc_unnamed"))
        if not carries_status(r):
            S.append(t("st_line", ref=md_esc(x["ref"]), doc=docname, text=T["st_none"]))
            continue
        after = {"accepted": T["st_accepted"],
                 "agreed-in-direction": t("st_agreed", step=md_esc(clean(x["next_step"]))),
                 "deferred": t("st_deferred", date=x.get("return_date")),
                 "declined": T["st_declined"]}[x["outcome"]]
        S.append(t("st_line", ref=md_esc(x["ref"]), doc=docname, text=t("st_status", status=st, date=call, after=after)))
    for r in missing:
        S.append(t("st_line", ref=md_esc(r["ref"]), doc=md_esc(r.get("document") or t("doc_unnamed")), text=T["st_missing"]))
    S.append("")

    # carry-over.json
    items, leaving = [], []
    for r in docket["rows"]:
        x = by.get(r["ref"])
        base = {"ref": r["ref"], "decision_asked": r.get("decision_asked"), "document": r.get("document"),
                "type": r.get("type"), "labelled_on": r.get("labelled_on"), "carried_from": r.get("carried_from") or call}
        if x is None:
            base["state"] = "no-outcome-recorded" if r in missing else r.get("state")
            base["state_detail"] = r.get("state_detail")
            items.append(base)
        elif x["outcome"] in ("accepted", "declined"):
            leaving.append({"ref": r["ref"], "outcome": x["outcome"],
                            "leaves_when": T["leaves_accepted"] if x["outcome"] == "accepted" else T["leaves_declined"]})
        else:
            base.update({"state": "agreed-in-direction" if x["outcome"] == "agreed-in-direction" else "deferred",
                         "last_outcome": x["outcome"], "basis": x["basis"], "next_step": clean(x["next_step"]),
                         "owner_role": clean(x["owner_role"]), "due": x["due"], "return_date": x.get("return_date")})
            items.append(base)
    carry = {"schema": CARRY_SCHEMA, "call_date": call, "items": items, "leaving": leaving}

    out = args["out"]
    os.makedirs(out, exist_ok=True)
    for name, text in (("minutes-outcomes.md", M), ("decision-log-rows.md", D), ("status-lines.md", S)):
        with open(os.path.join(out, name), "w", encoding="utf-8") as fh:
            fh.write("\n".join(text) + "\n")
    with open(os.path.join(out, "carry-over.json"), "w", encoding="utf-8") as fh:
        json.dump(carry, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    if merged is not None:
        with open(os.path.join(out, "decisions-README.merged.md"), "wb") as fh:
            fh.write(merged)
    print("docket: record drafts for %s written to %s (%d outcome(s), %d with no outcome recorded%s)"
          % (call, out, len(oc["outcomes"]), len(missing),
             ", merged decision log written" if merged is not None else ""))
    return 0


# ------------------------------------------------------------------ main

def usage_error(msg):
    sys.stderr.write("docket: %s\n" % msg)
    sys.stderr.write("usage: docket.sh build|record ... (see docket.sh --help)\n")
    return 2


def parse_args(argv):
    out, i = {}, 0
    while i < len(argv):
        a = argv[i]
        if not a.startswith("--") or i + 1 >= len(argv):
            raise SystemExit(usage_error("bad argument %r" % a))
        out[a[2:]] = argv[i + 1]
        i += 2
    return out


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        sys.stdout.write(HELP)
        return 0 if argv else 2
    if argv == ["--strings"]:
        json.dump({"templates": T, "words": word_list(),
                   "slots": {"role": sorted(ROLE_WORDS.values()), "words": word_list(),
                             "outcome": sorted(set(OUTCOME_WORDS.values()) | {v.lower() for v in OUTCOME_WORDS.values()})}},
                  sys.stdout, indent=1, ensure_ascii=False)
        sys.stdout.write("\n")
        return 0
    try:
        args = parse_args(argv[1:])
        if argv[0] == "build":
            return cmd_build(args)
        if argv[0] == "record":
            return cmd_record(args)
        return usage_error("unknown subcommand %r" % argv[0])
    except Fail as exc:
        sys.stderr.write("docket: %s\n" % exc)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
