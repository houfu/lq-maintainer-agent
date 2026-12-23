# Fixtures for docket.sh

Synthetic data only: invented items, invented ADR numbers, role names, no
real people. Used by `ci/scripts/test-docket.sh`.

- `reconcile.json` — a reconcile result, as `reconcile-record.sh` writes it.
- `items-week1.json` — eight labelled items for the call on 2026-12-23
  (tests pass `--today 2026-12-21`).
- `outcomes-week1.json` — what the minutes-taker records after that call.
- `items-week2.json` — the same queue a week later (call 2026-12-30).
- `items-hostile.json` — item text that tries to inject markup.
- `decisions-README.md` — a synthetic decision log with one five-column table,
  used to test `docket.sh record --log-file`.
