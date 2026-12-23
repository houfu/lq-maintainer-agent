#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "fail python3-missing python3 is needed to run this check"; exit 2; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """check-adr.sh -- check the header and number of one ADR or mini-PRD

One self-contained file. Python 3 standard library only, no imports from any
repository, so a contributor can download this file alone, run it before
opening a pull request, and a project's CI can run a copy of it.
It gives no opinion on the content of a decision. It checks the header, the
status words, the number, and (when given the record) whether the file
agrees with the committee's decision log.

Usage:
  check-adr.sh <file> [--kind adr|mini-prd] [--record record.json]
                      [--open-prs prs.json] [--pr N] [--legacy]
  check-adr.sh --all <dir> [--legacy] [--record record.json]
                      [--open-prs prs.json]

  <file>          an ADR (docs/adr/NNNN-name.md) or a mini-PRD
                  (docs/contribute/mini-prds/name.md). The kind is read from
                  the path unless --kind is given.
  --record F      record.json written by `pull-record.sh`
                  (lq-maintainer-agent:record:v1). Adds three checks: the
                  number clashes with no other ADR in the record; an
                  Accepted status has a decision-log row or a minutes entry
                  naming the number; a Proposed status does not contradict a
                  log row that records acceptance.
  --open-prs F    a JSON list of {"number": 880, "adr_numbers": ["0048"]}.
                  Adds one check: no other open pull request claims the number.
  --pr N          this file's own pull request number, left out of that check.
  --legacy        read the project's older header shapes (`**Status:** X`,
                  `- **Status:** X`, `Status: X`) as well as they can be read.
                  Shape problems become warnings. Number and status-word
                  problems still fail.
  --all DIR       check every ADR file in DIR (README and index files are
                  skipped) and fail on a number used by two files. Prints
                  only warnings and failures, plus one `ok` line per clean file.

Output: one line per check, `ok|warn|fail <code> <sentence>`, then one total
line `total: <n> checks, <f> fail, <w> warn`. Each fail line says what is
wrong and what to write instead.
Exit: 0 no failures, 1 one or more failures, 2 usage error or unreadable input.

The header is a block of `- **Field:** value` lines straight after the title.
The value `n/a` or `none` is a complete answer where a field does not apply
yet. The number is written `ADR-XXXX` until the pull request is merged;
numbers are given at merge by a person.
"""

import datetime
import json
import os
import re
import sys

STATUSES = ["Draft", "Proposed", "Accepted", "Rejected", "Superseded", "Withdrawn"]
DELIVERY = ["not open", "open for contribution", "in progress", "shipped"]

ADR_FIELDS = ["Status", "Proposed on", "Decided on", "Decided by", "Basis", "Minutes",
              "Owner", "Supersedes", "Superseded by", "Pull request", "Tracking issue", "Number"]
PRD_FIELDS = ["Decision", "Delivery", "Owner", "Linked issue", "Related ADRs",
              "Decision record", "Effort", "Contributor profile"]
ADR_SECTIONS = ["Summary", "Context", "Decision drivers", "Options considered", "Decision",
                "Not decided here", "Consequences", "Cross-references"]

NONE_WORDS = {"", "n/a", "na", "none", "not yet decided", "not decided", "tbc", "-", "\u2014", "\u2013",
              "pending", "not applicable"}
BODY_WORDS = ("committee", "maintainer", "group", "board", "council", "call", "panel", "team",
              "steering", "meeting", "consensus", "working group")

BULLET_RX = re.compile(r"^\s*[-*]\s+\*\*([^*:]+?):?\*\*:?\s*(.*)$")
BOLD_RX = re.compile(r"^\*\*([^*:]+?):?\*\*:?\s*(.*)$")
PLAIN_RX = re.compile(r"^([A-Za-z][A-Za-z -]{1,28}):\s+(.*)$")
PLAIN_KNOWN = {"status", "date", "owner", "owners", "decision-makers", "decision makers",
               "context", "related", "affected components", "deciders", "proposed on",
               "decided on", "decided by", "supersedes", "superseded by", "number"}
DATE_RX = re.compile(r"\b(\d{4}-\d{2}-\d{2})\b")


class Usage(Exception):
    pass


def norm(s):
    return re.sub(r"\s+", " ", s.strip().lower())


def is_none(v):
    return norm(v) in NONE_WORDS


def valid_date(s):
    try:
        datetime.date.fromisoformat(s)
        return True
    except ValueError:
        return False


def pad(n):
    return n.zfill(4) if n.isdigit() else n


class Report:
    def __init__(self, prefix=""):
        self.lines = []
        self.prefix = prefix

    def add(self, level, code, sentence):
        self.lines.append((level, code, self.prefix + sentence))

    def ok(self, code, s):
        self.add("ok", code, s)

    def warn(self, code, s):
        self.add("warn", code, s)

    def fail(self, code, s):
        self.add("fail", code, s)

    def counts(self):
        f = sum(1 for l in self.lines if l[0] == "fail")
        w = sum(1 for l in self.lines if l[0] == "warn")
        return len(self.lines), f, w


def read_text(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError) as e:
        raise Usage("cannot read %s: %s" % (path, e.__class__.__name__))


def load_json(path, what):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError) as e:
        raise Usage("cannot read %s %s: %s" % (what, path, e.__class__.__name__))


def parse(text):
    """-> dict(title, fields{key: [name, value, shape]}, headings). The header is every
    field line between the title and the first `---` or `## ` heading."""
    text = re.sub(r"<!--.*?-->", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    lines = text.splitlines()
    title, ti = "", -1
    for i, l in enumerate(lines):
        if l.startswith("# "):
            title, ti = l[2:].strip(), i
            break
    fields, last = {}, None
    for i in range(ti + 1, len(lines)):
        l = lines[i]
        if l.strip() == "---" or l.startswith("## "):
            break
        if not l.strip():
            continue
        m, shape = BULLET_RX.match(l), "bullet-list"
        if not m:
            m, shape = BOLD_RX.match(l), "bold-lines"
        if not m:
            m, shape = PLAIN_RX.match(l), "plain"
            if m and norm(m.group(1)) not in PLAIN_KNOWN:
                m = None
        if m:
            name = re.sub(r"\s+", " ", m.group(1).strip())
            key = norm(name)
            if key not in fields:
                fields[key] = [name, m.group(2).strip(), shape]
            last = key
        elif last and l.startswith((" ", "\t")):
            fields[last][1] = (fields[last][1] + " " + l.strip()).strip()
        else:
            last = None
    headings = [l[3:].strip() for l in lines if l.startswith("## ")]
    return {"title": title, "fields": fields, "headings": headings}


def get(doc, name, *alts):
    for n in (name,) + alts:
        f = doc["fields"].get(norm(n))
        if f:
            return f[1]
    return None


def status_parts(v):
    m = re.match(r"\W*([A-Za-z]+)", v or "")
    word = m.group(1) if m else ""
    d = DATE_RX.search(v or "")
    return word, (d.group(1) if d else None)


def canon_word(word):
    for s in STATUSES:
        if s.lower() == word.lower():
            return s
    return None


def number_of(doc, filename):
    """-> (value as written or None, 4-digit or 'XXXX' or None)"""
    raw = get(doc, "Number")
    src = raw
    if raw is None:
        m = re.match(r"ADR[-\s]?(\d{4}|XXXX)\b", doc["title"], re.I)
        src = m.group(0) if m else None
    if src is None:
        return None, None
    m = re.match(r"\s*(?:ADR[-\s]?)?(\d{4}|XXXX)\s*$", src, re.I) if raw is not None else \
        re.match(r"ADR[-\s]?(\d{4}|XXXX)", src, re.I)
    if not m:
        return src, "bad"
    return src, m.group(1).upper()


def file_number(filename):
    m = re.match(r"(\d{4})(?:-|\.|$)", os.path.basename(filename))
    return m.group(1) if m else None


def check_file(path, kind, legacy, record, prs, own_pr, rep):
    text = read_text(path)
    doc = parse(text)
    base = os.path.basename(path)
    fields = doc["fields"]
    names = ADR_FIELDS if kind == "adr" else PRD_FIELDS
    status_key = "Status" if kind == "adr" else "Decision"

    # --- header shape ---
    if not fields:
        rep.fail("header-shape", "no header found. Put a block of `- **Field:** value` lines straight after the title "
                 "(see templates/adr.md or templates/mini-prd.md).")
        return None
    skey = norm(status_key)
    shapes = {f[2] for f in fields.values()}
    if legacy:
        if shapes == {"bullet-list"}:
            rep.ok("header-shape", "the header uses the current `- **Field:** value` shape.")
        else:
            rep.warn("header-shape", "the header is in an older shape (%s). It was read as well as it could be. "
                     "Move to `- **Field:** value` lines when you next edit it." % ", ".join(sorted(shapes)))
    else:
        if shapes == {"bullet-list"}:
            rep.ok("header-shape", "the header uses `- **Field:** value` lines.")
        else:
            rep.fail("header-shape", "the header is not in the fixed shape (found: %s). Write every header field as "
                     "`- **Field:** value` on its own line, with no blank line between them." % ", ".join(sorted(shapes)))

    # --- fields present and non-empty ---
    missing, placeholder, empty = [], [], []
    for n in names:
        f = fields.get(norm(n))
        if f is None:
            missing.append(n)
        elif re.search(r"<[^<>\n]+>", f[1]):
            placeholder.append(n)
        elif not f[1].strip():
            empty.append(n)
    if legacy:
        problems = missing + empty + placeholder
        # the old shapes never had most fields; only the status word is required here
        if problems:
            rep.warn("header-fields", "older headers lack some current fields (%s). Not required for an existing file."
                     % ", ".join(problems))
        else:
            rep.ok("header-fields", "every current header field is present.")
    else:
        for n in names:
            if n in missing:
                rep.fail("field-" + n.lower().replace(" ", "-"),
                         "the header has no `%s` field. Add `- **%s:** <value>` (write `n/a` if it does not apply yet)." % (n, n))
            elif n in placeholder:
                rep.fail("field-" + n.lower().replace(" ", "-"),
                         "`%s` still holds template text in angle brackets. Replace it with the real value." % n)
            elif n in empty:
                rep.fail("field-" + n.lower().replace(" ", "-"),
                         "`%s` is empty. Write the value, or `n/a` if it does not apply yet." % n)
            else:
                rep.ok("field-" + n.lower().replace(" ", "-"), "`%s` is present." % n)

    # --- status ---
    sval = get(doc, status_key)
    if sval is None:
        if legacy:
            rep.fail("status-word", "no status found. Write `Status: ` with one of %s." % ", ".join(STATUSES))
        sword = None
        sdate = None
    else:
        word, sdate = status_parts(sval)
        sword = canon_word(word)
        if sword is None:
            rep.fail("status-word", "the status `%s` is not one of the six words. Write one of: %s."
                     % (word or sval[:20], ", ".join(STATUSES)))
        elif word != sword:
            if legacy:
                rep.warn("status-word", "the status is `%s`; the project writes `%s` with a capital." % (word, sword))
            else:
                rep.fail("status-word", "write the status as `%s`, not `%s`." % (sword, word))
        else:
            rep.ok("status-word", "the status is %s." % sword)
        if sword:
            if sdate is None and legacy:
                sdate = None
                dd = get(doc, "Date")
                if dd and DATE_RX.search(dd):
                    sdate = DATE_RX.search(dd).group(1)
            if sdate and valid_date(sdate):
                rep.ok("status-date", "the status carries its date, %s." % sdate)
            elif legacy:
                rep.warn("status-date", "the status has no date. Write it as `%s (YYYY-MM-DD)`." % sword)
            else:
                rep.fail("status-date", "the status has no valid date. Write it as `%s (YYYY-MM-DD)`." % sword)

    # --- Proposed on / Delivery ---
    if kind == "adr" and not legacy and "proposed on" in fields and "Proposed on" not in placeholder:
        v = get(doc, "Proposed on")
        if is_none(v) or (DATE_RX.match(v) and valid_date(v[:10])):
            rep.ok("proposed-on", "`Proposed on` is a date or `n/a`.")
        else:
            rep.fail("proposed-on", "`Proposed on` should be a date written YYYY-MM-DD, not `%s`." % v[:30])
    if kind == "mini-prd":
        dv = get(doc, "Delivery")
        if dv is not None and "Delivery" not in placeholder:
            if norm(dv) in DELIVERY:
                rep.ok("delivery", "delivery is `%s`." % norm(dv))
            elif legacy:
                rep.warn("delivery", "delivery `%s` is not one of: %s." % (dv[:30], ", ".join(DELIVERY)))
            else:
                rep.fail("delivery", "delivery `%s` is not one of: %s." % (dv[:30], ", ".join(DELIVERY)))

    # --- Accepted needs a date, a deciding body and a minutes link ---
    if sword == "Accepted":
        if kind == "adr":
            dec_on, dec_by = get(doc, "Decided on"), get(doc, "Decided by")
            basis, mins = get(doc, "Basis"), get(doc, "Minutes")
        else:
            dec_on, dec_by, basis = sdate, "x", "x"
            mins = get(doc, "Decision record")
        if dec_on is None and legacy:
            dec_on = sdate
        problems = []
        if not (dec_on and DATE_RX.search(dec_on) and valid_date(DATE_RX.search(dec_on).group(1))):
            problems.append(("decided-on", "has no decided-on date. Write `Decided on: YYYY-MM-DD`." if kind == "adr"
                             else "has no decision date. Write `Decision: Accepted (YYYY-MM-DD)`."))
        if kind == "adr":
            if dec_by is None or is_none(dec_by):
                problems.append(("decided-by", "names no deciding body. Write the body that decided, for example "
                                 "`the committee`, not a person's name."))
            else:
                words = dec_by.strip().split()
                if not any(w in dec_by.lower() for w in BODY_WORDS) and 2 <= len(words) <= 3 \
                        and all(w[:1].isupper() for w in words):
                    rep.warn("decided-by-body", "`Decided by` reads like a person's name. Name the body that decided "
                             "(for example `the committee`).")
            if basis is None or is_none(basis):
                problems.append(("decided-basis", "gives no basis. Write how it was decided: `vote`, "
                                 "`consensus at the call` or `async`."))
        if mins is None or is_none(mins) or not re.search(r"https?://|/|\.md\b", mins):
            problems.append(("minutes-link", "has no minutes link. Link the minutes that record the decision "
                             "(a URL or a path ending `.md`)."))
        label = "An Accepted " + ("ADR" if kind == "adr" else "mini-PRD") + " "
        if not problems:
            rep.ok("accepted-evidence", "the Accepted status has a date, a deciding body and a minutes link.")
        for code, msg in problems:
            if legacy:
                rep.warn(code, label + msg)
            else:
                rep.fail(code, label + msg)

    # --- Superseded names what supersedes it ---
    if sword == "Superseded":
        by = get(doc, "Superseded by")
        text_hay = " ".join(str(f[1]) for f in fields.values()) if legacy else (by or "")
        if (by is not None and not is_none(by) and re.search(r"\d{4}|ADR", by)) or \
                (legacy and re.search(r"superseded by[^.\n]*\d{4}", text_hay, re.I)):
            rep.ok("superseded-by", "the Superseded status names what supersedes it.")
        else:
            rep.fail("superseded-by", "the status is Superseded but no superseding ADR is named. "
                     "Write `Superseded by: ADR-NNNN`.")

    if kind != "adr":
        return None

    # --- number ---
    written, num = number_of(doc, base)
    fnum = file_number(base)
    if num is None:
        rep.fail("number-format", "no number found. Write `- **Number:** ADR-XXXX` until merge, then the four digits.")
    elif num == "bad":
        rep.fail("number-format", "the number `%s` is not valid. Write `ADR-XXXX` until merge, or four digits like 0101."
                 % (written or "")[:20])
    elif num == "XXXX":
        rep.ok("number-format", "the number is ADR-XXXX; a person gives the number at merge.")
    else:
        rep.ok("number-format", "the number is %s." % num)
        if fnum is None:
            rep.fail("number-filename", "the file name does not start with the four-digit number. "
                     "Name the file `%s-<short-name>.md`." % num)
        elif fnum != num:
            rep.fail("number-filename", "the number %s does not match the file name, which starts %s. "
                     "Make them the same." % (num, fnum))
        else:
            rep.ok("number-filename", "the number matches the file name.")
    # legacy title number against filename
    if legacy and num is None:
        tm = re.match(r"ADR[-\s]?(\d{4})", doc["title"], re.I)
        if tm and fnum and tm.group(1) != fnum:
            rep.fail("number-filename", "the title says %s but the file name starts %s." % (tm.group(1), fnum))

    # --- body sections (older files keep their own sections) ---
    hs = [h.lower() for h in doc["headings"]]
    want = [s.lower() for s in ADR_SECTIONS]
    pos, bad = -1, []
    for s in want:
        idx = next((i for i, h in enumerate(hs) if h == s), None)
        if idx is None:
            bad.append(s)
        elif idx < pos:
            bad.append(s + " (out of order)")
        else:
            pos = idx
    if legacy:
        pass
    elif bad:
        rep.warn("body-sections", "the body does not follow the standard section order. Missing or out of order: %s."
                 % ", ".join(bad))
    else:
        rep.ok("body-sections", "the body sections are in the standard order.")

    # --- record agreement ---
    real = num if num and num not in ("bad", "XXXX") else None
    if record is not None:
        if real is None:
            rep.ok("record-number", "no number is allocated yet, so the record has nothing to compare.")
        else:
            adrs = [a for a in (record.get("adrs") or []) if isinstance(a, dict)]
            decs = [d for d in (record.get("decisions") or []) if isinstance(d, dict)]
            mtgs = [m for m in (record.get("meetings") or []) if isinstance(m, dict)]
            nums = lambda x: [pad(str(n)) for n in (x.get("adr_numbers") or [])]
            others = [a for a in adrs
                      if pad(str(a.get("number", ""))) == real and os.path.basename(a.get("path") or "") != base]
            if others:
                rep.fail("record-clash", "ADR %s is already used by %s at the pinned commit. A person gives the next free number "
                         "at merge (reconcile-record.sh --next-number)." % (real, ", ".join(sorted(os.path.basename(a.get("path") or "?") for a in others))))
            else:
                rep.ok("record-clash", "no other ADR at the pinned commit uses %s." % real)
            rows = [d for d in decs if real in nums(d)]
            mins = [m for m in mtgs if real in nums(m) and not m.get("records_no_acceptances")]
            if sword == "Accepted":
                if rows or mins:
                    rep.ok("record-accepted", "the record has a decision-log row or a minutes entry naming %s." % real)
                else:
                    log_dates = sorted(d["date"] for d in decs
                                       if isinstance(d.get("date"), str) and valid_date(d["date"][:10]))
                    mine = next((a for a in adrs if os.path.basename(a.get("path") or "") == base), {})
                    adr_date = get(doc, "Decided on") if kind == "adr" else None
                    adr_date = DATE_RX.search(adr_date).group(1) if adr_date and DATE_RX.search(adr_date) else None
                    adr_date = adr_date or sdate or mine.get("decided_on") or mine.get("status_date")
                    adr_date = adr_date[:10] if isinstance(adr_date, str) and valid_date(adr_date[:10]) else None
                    first = log_dates[0][:10] if log_dates else None
                    if first and adr_date and adr_date < first:
                        rep.warn("record-accepted-predates-log", "accepted on %s, before the decision log began on %s; "
                                 "no row is expected" % (adr_date, first))
                    elif first and adr_date is None:
                        msg = ("the status is Accepted, no log row or minutes entry names %s, and the file has no date "
                               "to show it predates the log. Add `Decided on: YYYY-MM-DD` or the log row." % real)
                        if legacy:
                            rep.warn("record-accepted-no-date", msg)
                        else:
                            rep.fail("record-accepted", msg)
                    else:
                        rep.fail("record-accepted", "the status is Accepted but the decision log and the minutes name no "
                                 "acceptance of %s. Add the log row (or correct the status) before merge." % real)
            if sword in ("Proposed", "Draft"):
                acc = [d for d in rows if re.search(r"accept", str(d.get("status_raw") or ""), re.I)
                       and not re.search(r"not accept|unaccept|rejected", str(d.get("status_raw") or ""), re.I)]
                if acc:
                    rep.fail("record-proposed", "the status is %s but decision-log row %s records acceptance. "
                             "Update the status line with the minutes link, or ask why the row says accepted."
                             % (sword, ", ".join(str(d.get("row", "?")) for d in acc)))
                else:
                    rep.ok("record-proposed", "no decision-log row records acceptance of %s." % real)
    # --- open pull requests ---
    if prs is not None:
        if real is None:
            rep.ok("prs-clash", "no number is allocated yet, so no open pull request can clash.")
        else:
            hit = [p for p in prs if real in [pad(str(x)) for x in p.get("adr_numbers", [])]
                   and (own_pr is None or p.get("number") != own_pr)]
            if hit:
                rep.fail("prs-clash", "ADR %s is also claimed by open pull request %s. Agree a different number with "
                         "its author." % (real, ", ".join("#%s" % p.get("number") for p in hit)))
            else:
                rep.ok("prs-clash", "no other open pull request claims %s." % real)
    return real


def adr_files(d):
    try:
        names = sorted(os.listdir(d))
    except OSError as e:
        raise Usage("cannot read directory %s: %s" % (d, e.__class__.__name__))
    out = [os.path.join(d, n) for n in names
           if n.lower().endswith(".md") and n.lower() not in ("readme.md", "index.md")
           and os.path.isfile(os.path.join(d, n))]
    if not out:
        raise Usage("no ADR files found in %s" % d)
    return out


def emit(lines, only_problems=False):
    for lvl, code, s in lines:
        print("%s %s %s" % (lvl, code, s))


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        sys.stdout.write(HELP)
        return 0 if argv else 2
    target, kind, rec_p, prs_p, legacy, all_dir, own_pr = None, None, None, None, False, None, None
    i = 0
    try:
        while i < len(argv):
            a = argv[i]
            if a in ("--kind", "--record", "--open-prs", "--all", "--pr"):
                if i + 1 >= len(argv):
                    raise Usage("%s needs a value" % a)
                v = argv[i + 1]
                i += 2
                if a == "--kind":
                    if v not in ("adr", "mini-prd"):
                        raise Usage("--kind must be adr or mini-prd")
                    kind = v
                elif a == "--record":
                    rec_p = v
                elif a == "--open-prs":
                    prs_p = v
                elif a == "--all":
                    all_dir = v
                else:
                    if not v.isdigit():
                        raise Usage("--pr needs a pull request number")
                    own_pr = int(v)
            elif a == "--legacy":
                legacy = True
                i += 1
            elif a.startswith("-"):
                raise Usage("unknown option %s" % a)
            else:
                if target is not None:
                    raise Usage("only one file at a time; use --all DIR for a directory")
                target = a
                i += 1
        if (target is None) == (all_dir is None):
            raise Usage("give one file, or --all DIR")
        record = load_json(rec_p, "record") if rec_p else None
        if record is not None and not isinstance(record, dict):
            raise Usage("record is not a JSON object")
        prs = load_json(prs_p, "open pull requests") if prs_p else None
        if prs is not None and not isinstance(prs, list):
            raise Usage("open pull requests file must be a JSON list")
        if prs is not None and any(not isinstance(p, dict) for p in prs):
            raise Usage("open pull requests file must be a list of objects")

        if all_dir:
            reports, seen = [], {}
            for f in adr_files(all_dir):
                rep = Report(os.path.basename(f) + ": ")
                real = check_file(f, "adr", legacy, record, prs, own_pr, rep)
                if real is None:
                    n = file_number(f)
                    real = n
                if real:
                    seen.setdefault(real, []).append(os.path.basename(f))
                reports.append((f, rep))
            lines = []
            for f, rep in reports:
                probs = [l for l in rep.lines if l[0] != "ok"]
                lines.extend(probs if probs else [("ok", "file-clean", os.path.basename(f) + ": no problems found.")])
            dup = Report()
            for n, fs in sorted(seen.items()):
                if len(fs) > 1:
                    dup.fail("duplicate-number", "ADR %s is used by %d files (%s). Each number can belong to one file; "
                             "renumber the newer one." % (n, len(fs), ", ".join(fs)))
            if not dup.lines:
                dup.ok("duplicate-number", "no number is used by two files.")
            lines.extend(dup.lines)
        else:
            k = kind or ("mini-prd" if "mini-prd" in target.replace("\\", "/").lower() else "adr")
            rep = Report()
            check_file(target, k, legacy, record, prs, own_pr, rep)
            lines = rep.lines
    except Usage as e:
        print("fail usage %s" % e)
        return 2
    emit(lines)
    f = sum(1 for l in lines if l[0] == "fail")
    w = sum(1 for l in lines if l[0] == "warn")
    print("total: %d checks, %d fail, %d warn" % (len(lines), f, w))
    return 1 if f else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
