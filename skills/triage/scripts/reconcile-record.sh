#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "reconcile-record: python3 missing (fail-closed)" >&2; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """lq-maintainer-agent -- skills/triage/scripts/reconcile-record.sh

Say where the ADRs, the decision log and the minutes disagree. It reads
one record.json (schema lq-maintainer-agent:record:v1, written by
pull-record.sh) and nothing else: no network, no execution, python3
stdlib only. It states what each source says. It words no
recommendation and no question, and it decides nothing.

Usage:
  reconcile-record.sh --record record.json [--out reconcile.json]
                      [--text | --index | --next-number]
                      [--fail-on KIND[,KIND]]

  --record PATH     the record.json to read (required)
  --out PATH        write reconcile.json (schema lq-maintainer-agent:reconcile:v1)
  --text            print a plain list, grouped by kind with counts, one line
                    per finding, for the top of the committee docket. It states
                    the two pinned commits first.
  --index           print the ADR index as a markdown table (for
                    docs/adr/README.md): Number, Title, Status, Decided on,
                    Decision record, Supersedes / Superseded by. Sorted by
                    number. Same input, same bytes.
  --next-number     print the next free ADR number: one more than the highest
                    number in any ADR file or any decision-log row (provisional
                    rows too), four digits. Stderr says which source held it
                    ("file" or "log row N").
  --fail-on KINDS   exit 3 when any finding of those kinds exists (CI use)

At least one of --out, --text, --index, --next-number is required. Only one
of --text, --index, --next-number may be given (they share stdout).

Finding kinds (reconcile.json `kind`, with `detail_code` values):
  accepted-without-log-row       ADR status Accepted; no decision-log row names its
                                 number. detail_code: predates-log (its date, decided_on
                                 else status_date, is before the earliest dated log row),
                                 no-date (neither date present), no-row (on or after the
                                 earliest log row date, or no dated rows exist).
  accepted-date-not-in-minutes   ADR says it was accepted on a date; a meeting on that
                                 date exists and records no acceptances
                                 (minutes-record-no-acceptances) or does not mention
                                 the number (minutes-do-not-mention). The date is
                                 decided_on, else status_date.
  log-row-without-merged-adr     a log row names a number with no ADR file at the
                                 pinned commit.                  no-adr-file
  duplicate-number               two or more ADR files share a number.   same-number
  provisional-number             a log row marked provisional or "to be
                                 confirmed".                     row-marked-provisional
  proposed-but-cited             ADR still Proposed, and a log row's status says
                                 accepted or adopted (log-row-accepted), or an
                                 Accepted ADR lists it under supersedes / relates
                                 (cited-by-accepted-adr).
  status-unknown                 the status could not be normalised.  unnormalised
  no-deciding-body               Accepted with no deciding body present.   no-body

Each finding carries identifiers and paths only: adr (a number, or null for
a provisional row that names none), detail_code, refs (ADR paths, log rows
as decisions:row:N, meeting paths). No prose from the record is copied.
counts (by kind) and detail_counts (by kind:detail_code) list only non-zero entries.

Fail closed: a missing file, unparseable JSON, a wrong or missing `schema`,
or a missing required key exits 1 with a one-line reason and writes
nothing.

Exit codes: 0 ran (findings or not), 1 error, 2 usage, 3 --fail-on matched.
"""

import json
import os
import re
import sys
import tempfile

SCHEMA_IN = "lq-maintainer-agent:record:v1"
SCHEMA_OUT = "lq-maintainer-agent:reconcile:v1"
KINDS = [
    "accepted-without-log-row",
    "accepted-date-not-in-minutes",
    "log-row-without-merged-adr",
    "duplicate-number",
    "provisional-number",
    "proposed-but-cited",
    "status-unknown",
    "no-deciding-body",
]
VOCAB = {"Draft", "Proposed", "Accepted", "Rejected", "Superseded", "Withdrawn"}
ACCEPTED_WORDS = re.compile(r"\b(accepted|adopted)\b", re.I)


class Fail(Exception):
    pass


def num4(v):
    """Normalise an ADR number-ish value to four digits, or None."""
    m = re.search(r"\d+", str(v))
    if not m:
        return None
    return m.group(0).zfill(4)


def need(d, key, where):
    if not isinstance(d, dict) or key not in d:
        raise Fail("record missing required key %s.%s" % (where, key) if where else "record missing required key %s" % key)
    return d[key]


def load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            rec = json.load(fh)
    except OSError as e:
        raise Fail("cannot read record: %s" % (e.strerror or e))
    except ValueError:
        raise Fail("record is not valid JSON")
    if not isinstance(rec, dict):
        raise Fail("record is not a JSON object")
    if rec.get("schema") != SCHEMA_IN:
        raise Fail("record schema is not %s" % SCHEMA_IN)
    for sec in ("canon", "community"):
        s = need(rec, sec, "")
        need(s, "commit", sec)
        if not isinstance(s["commit"], str) or not s["commit"]:
            raise Fail("record %s.commit is empty" % sec)
    for key in ("adrs", "decisions", "meetings"):
        if not isinstance(need(rec, key, ""), list):
            raise Fail("record %s is not a list" % key)
    for i, a in enumerate(rec["adrs"]):
        for k in ("number", "path", "status"):
            need(a, k, "adrs[%d]" % i)
        if num4(a["number"]) is None:
            raise Fail("record adrs[%d].number has no digits" % i)
    for i, d in enumerate(rec["decisions"]):
        for k in ("row", "adr_numbers"):
            need(d, k, "decisions[%d]" % i)
        if not isinstance(d["adr_numbers"], list):
            raise Fail("record decisions[%d].adr_numbers is not a list" % i)
    for i, m in enumerate(rec["meetings"]):
        for k in ("date", "path"):
            need(m, k, "meetings[%d]" % i)
    return rec


def adr_date(a):
    return a.get("decided_on") or a.get("status_date") or None


def log_start(rec):
    """Earliest dated decision-log row, or None."""
    ds = [r["date"] for r in rec["decisions"] if r.get("date")]
    return min(ds) if ds else None


def analyse(rec):
    """Return a list of findings: dicts with kind, adr, detail_code, refs, text."""
    adrs = sorted(rec["adrs"], key=lambda a: (num4(a["number"]), a["path"]))
    rows = rec["decisions"]
    meetings = rec["meetings"]
    by_num = {}
    for a in adrs:
        by_num.setdefault(num4(a["number"]), []).append(a)
    row_nums = {}
    for r in rows:
        for n in r["adr_numbers"]:
            n4 = num4(n)
            if n4:
                row_nums.setdefault(n4, []).append(r)
    start = log_start(rec)
    out = []

    def add(kind, adr, code, refs, text):
        out.append({"kind": kind, "adr": adr, "detail_code": code, "refs": sorted(set(refs)), "text": text})

    for a in adrs:
        n = num4(a["number"])
        st = a["status"]
        dt = adr_date(a)
        if st == "Accepted":
            has_row = n in row_nums
            if not has_row:
                if not dt:
                    code, why = "no-date", "it has no acceptance date"
                elif start is not None and dt < start:
                    code, why = "predates-log", "the log began on %s" % start
                else:
                    code, why = "no-row", "no decision-log row names it"
                add("accepted-without-log-row", n, code, [a["path"]],
                    "ADR %s: header says Accepted%s; %s%s" % (n, " " + dt if dt else "", why,
                                                             "" if code == "no-row" else "; no decision-log row names it"))
            if not a.get("deciding_body_present"):
                add("no-deciding-body", n, "no-body", [a["path"]],
                    "ADR %s: header says Accepted; it names no deciding body" % n)
            if dt:
                ms = [m for m in meetings if m["date"] == dt]
                if ms:
                    # a meeting that mentions the number but records no acceptances does not count
                    good = any((not m.get("records_no_acceptances")) and n in [num4(x) for x in (m.get("adr_numbers") or [])]
                               for m in ms)
                    if not good:
                        none_rec = any(m.get("records_no_acceptances") for m in ms)
                        code = "minutes-record-no-acceptances" if none_rec else "minutes-do-not-mention"
                        what = "record no acceptances" if none_rec else "do not mention it"
                        add("accepted-date-not-in-minutes", n, code, [a["path"]] + [m["path"] for m in ms],
                            "ADR %s: header says Accepted %s; minutes of %s %s%s"
                            % (n, dt, dt, what, "" if has_row else "; no log row"))
        elif st == "Proposed":
            for r in row_nums.get(n, []):
                if ACCEPTED_WORDS.search(str(r.get("status_raw") or "")):
                    add("proposed-but-cited", n, "log-row-accepted", [a["path"], "decisions:row:%s" % r["row"]],
                        "ADR %s: header says Proposed; log row %s records it as accepted or adopted" % (n, r["row"]))
            for b in adrs:
                if b["status"] != "Accepted" or b is a:
                    continue
                cited = [num4(x) for x in (b.get("supersedes") or []) + (b.get("relates") or [])]
                if n in cited:
                    bn = num4(b["number"])
                    add("proposed-but-cited", n, "cited-by-accepted-adr", [a["path"], b["path"]],
                        "ADR %s: header says Proposed; ADR %s (Accepted) lists it under supersedes or relates" % (n, bn))
        if st not in VOCAB:
            add("status-unknown", n, "unnormalised", [a["path"]],
                "ADR %s: status could not be normalised (header shape: %s)" % (n, a.get("header_shape") or "unknown"))

    for n in sorted(by_num):
        if len(by_num[n]) > 1:
            paths = [a["path"] for a in by_num[n]]
            add("duplicate-number", n, "same-number", paths,
                "ADR %s: %d files share this number (%s)" % (n, len(paths), ", ".join(sorted(paths))))

    for r in rows:
        refs_base = ["decisions:row:%s" % r["row"]]
        if r.get("provisional"):
            nums = [num4(x) for x in r["adr_numbers"] if num4(x)]
            if nums:
                for n in nums:
                    add("provisional-number", n, "row-marked-provisional", refs_base,
                        "ADR %s: log row %s marks the number provisional or to be confirmed" % (n, r["row"]))
            else:
                add("provisional-number", None, "row-marked-provisional", refs_base,
                    "Log row %s marks a number provisional or to be confirmed; it names none" % r["row"])
        seen = set()
        for x in r["adr_numbers"]:
            n = num4(x)
            if n and n not in by_num and n not in seen:
                seen.add(n)
                refs = list(refs_base)
                if r.get("minutes_path"):
                    refs.append(r["minutes_path"])
                add("log-row-without-merged-adr", n, "no-adr-file", refs,
                    "ADR %s: log row %s (%s) names it; no ADR file at the pinned commit"
                    % (n, r["row"], r.get("date") or "no date"))

    order = {k: i for i, k in enumerate(KINDS)}
    out.sort(key=lambda f: (order[f["kind"]], f["adr"] or "", f["detail_code"], f["refs"]))
    return out


def reconcile_json(rec, findings):
    counts = {}
    for f in findings:
        counts[f["kind"]] = counts.get(f["kind"], 0) + 1
    dcounts = {}
    for f in findings:
        k = "%s:%s" % (f["kind"], f["detail_code"])
        dcounts[k] = dcounts.get(k, 0) + 1
    return {
        "schema": SCHEMA_OUT,
        "record": {"canon_commit": rec["canon"]["commit"], "community_commit": rec["community"]["commit"]},
        "findings": [{k: f[k] for k in ("kind", "adr", "detail_code", "refs")} for f in findings],
        "counts": {k: counts[k] for k in KINDS if k in counts},
        "detail_counts": {k: dcounts[k] for k in sorted(dcounts)},
    }


def text_report(rec, findings):
    c, m = rec["canon"], rec["community"]
    lines = [
        "Record reconciliation: ADRs, decision log, minutes",
        "ADRs read at %s %s" % (c.get("repo", "canon"), c["commit"]),
        "Log and minutes read at %s %s" % (m.get("repo", "community"), m["commit"]),
        "",
    ]
    if not findings:
        lines.append("No findings.")
        return "\n".join(lines) + "\n"
    lines.append("Findings: %d" % len(findings))
    for k in KINDS:
        fs = [f for f in findings if f["kind"] == k]
        if not fs:
            continue
        lines += ["", "%s (%d)" % (k, len(fs))]
        if k == "accepted-without-log-row":
            start = log_start(rec)
            since = ("accepted since the log began, with no row" if start
                     else "accepted with no row (the record has no dated log rows)")
            subs = [("no-row", since),
                    ("predates-log", "accepted before the log began on %s" % start),
                    ("no-date", "no acceptance date in the file")]
            for code, label in subs:
                sub = [f for f in fs if f["detail_code"] == code]
                if sub:
                    lines.append("%s (%d)" % (label, len(sub)))
                    lines += ["- " + f["text"] for f in sub]
        else:
            lines += ["- " + f["text"] for f in fs]
    return "\n".join(lines) + "\n"


def cell(s):
    return str(s if s is not None else "").replace("|", "\\|").replace("\n", " ").strip()


def index_table(rec):
    adrs = sorted(rec["adrs"], key=lambda a: (num4(a["number"]), a["path"]))
    counts = {}
    for a in adrs:
        counts[num4(a["number"])] = counts.get(num4(a["number"]), 0) + 1
    lines = [
        "| Number | Title | Status | Decided on | Decision record | Supersedes / Superseded by |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for a in adrs:
        n = num4(a["number"])
        num = "[%s](%s)" % (n, os.path.basename(a["path"]))
        if counts[n] > 1:
            num += " (duplicate number)"
        st = a["status"] if a["status"] in VOCAB else "Unknown"
        dec = a.get("decided_on") or "not recorded"
        rec_cell = "[minutes](%s)" % a["minutes_link"] if a.get("minutes_link") else "none recorded"
        sup = ["Supersedes " + ", ".join(num4(x) or str(x) for x in a["supersedes"])] if a.get("supersedes") else []
        sby = ["Superseded by " + ", ".join(num4(x) or str(x) for x in a["superseded_by"])] if a.get("superseded_by") else []
        rel = "; ".join(sup + sby) or "none"
        lines.append("| %s | %s | %s | %s | %s | %s |" % (num, cell(a.get("title")) or "untitled", st, dec, rec_cell, rel))
    return "\n".join(lines) + "\n"


def next_number(rec):
    """Return (number, source): one more than the highest number held by an
    ADR file or a decision-log row. Source is "file" or "log row N"."""
    best, src = 0, "file"
    for a in rec["adrs"]:
        v = int(num4(a["number"]))
        if v > best:
            best, src = v, "file"
    for r in rec["decisions"]:
        for x in r.get("adr_numbers") or []:
            n = num4(x) if x is not None else None
            if n and int(n) > best:
                best, src = int(n), "log row %s" % r["row"]
    return "%04d" % (best + 1), src


def write_atomic(path, data):
    d = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".reconcile-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(data)
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def usage(msg):
    sys.stderr.write("reconcile-record: %s\n" % msg)
    sys.stderr.write("usage: reconcile-record.sh --record record.json [--out reconcile.json] [--text|--index|--next-number] [--fail-on KIND[,KIND]]\n")
    return 2


def main(argv):
    if "-h" in argv or "--help" in argv:
        sys.stdout.write(HELP)
        return 0
    opts = {"record": None, "out": None, "fail_on": None}
    modes = []
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--record", "--out", "--fail-on"):
            if i + 1 >= len(argv):
                return usage("%s needs a value" % a)
            opts[a[2:].replace("-", "_")] = argv[i + 1]
            i += 2
        elif a in ("--text", "--index", "--next-number"):
            modes.append(a)
            i += 1
        else:
            return usage("unknown argument %s" % a)
    if not opts["record"]:
        return usage("--record is required")
    if len(modes) > 1:
        return usage("give only one of --text, --index, --next-number")
    if not opts["out"] and not modes:
        return usage("give at least one of --out, --text, --index, --next-number")
    fail_kinds = []
    if opts["fail_on"] is not None:
        fail_kinds = [k for k in opts["fail_on"].split(",") if k]
        bad = [k for k in fail_kinds if k not in KINDS]
        if bad or not fail_kinds:
            return usage("--fail-on takes finding kinds: %s" % ", ".join(KINDS))
    try:
        rec = load(opts["record"])
        findings = analyse(rec)
        payload = json.dumps(reconcile_json(rec, findings), indent=2, sort_keys=True) + "\n"
        shown = None
        if modes == ["--text"]:
            shown = text_report(rec, findings)
        elif modes == ["--index"]:
            shown = index_table(rec)
        elif modes == ["--next-number"]:
            nn, nsrc = next_number(rec)
            shown = nn + "\n"
        if opts["out"]:
            try:
                write_atomic(opts["out"], payload)
            except OSError as e:
                raise Fail("cannot write %s: %s" % (opts["out"], e.strerror or e))
    except Fail as e:
        sys.stderr.write("reconcile-record: %s\n" % e)
        return 1
    if shown is not None:
        sys.stdout.write(shown)
    if modes == ["--next-number"]:
        sys.stderr.write("reconcile-record: highest number held by %s\n" % nsrc)
    if fail_kinds and any(f["kind"] in fail_kinds for f in findings):
        sys.stderr.write("reconcile-record: findings of a --fail-on kind exist\n")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
