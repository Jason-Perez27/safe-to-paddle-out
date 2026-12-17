"""Run a .sql file statement by statement and print each query's results.

Usage (from the repo root):
    python src/run_sql.py sql/01_profile.sql
    python src/run_sql.py sql/01_profile.sql --out reports/01_profile.txt

A line starting with "-- ## " before a query is used as that query's title.
If a query returns a "status" column containing FAIL (see sql/03_tests.sql),
the script exits with code 1 so an automated rebuild stops there.
Statements are separated by semicolons at the end of a line.
"""
from __future__ import annotations

import argparse
import re
import sys
import time
from pathlib import Path

import duckdb

REPO_ROOT = Path(__file__).resolve().parents[1]
DB_PATH = REPO_ROOT / "data" / "processed" / "beaches.duckdb"


def split_statements(sql: str) -> list[tuple[str | None, str]]:
    """Split SQL into (title, statement) pairs."""
    pieces = re.split(r";\s*(?:\n|$)", sql)
    out = []
    for piece in pieces:
        if not piece.strip():
            continue
        titles = re.findall(r"^--\s*##\s*(.+)$", piece, flags=re.MULTILINE)
        body = "\n".join(l for l in piece.splitlines() if not l.strip().startswith("--")).strip()
        if body:
            out.append((titles[-1].strip() if titles else None, body))
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Run a SQL file against DuckDB")
    parser.add_argument("sql_file", type=Path)
    parser.add_argument("--out", type=Path, help="also save the printed output to this file")
    parser.add_argument("--max-rows", type=int, default=60)
    args = parser.parse_args()

    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect(str(DB_PATH))
    lines: list[str] = []

    def emit(text: str = "") -> None:
        print(text, flush=True)
        lines.append(text)

    failed = 0
    statements = split_statements(args.sql_file.read_text(encoding="utf-8"))
    for title, stmt in statements:
        start = time.perf_counter()
        rel = con.sql(stmt)
        elapsed = time.perf_counter() - start
        # DDL (CREATE VIEW, DROP, ...) has no result worth printing
        if rel is None or not re.match(r"\s*(SELECT|WITH|SUMMARIZE|DESCRIBE|FROM|PIVOT)\b", stmt, re.I):
            continue
        df = rel.df()
        emit(f"\n=== {title or stmt.splitlines()[0][:70]}  ({elapsed:.1f}s, {len(df)} rows)")
        emit(df.to_string(index=False, max_rows=args.max_rows, max_colwidth=60))
        # Data quality tests: any query returning a status column with FAIL stops the run
        if "status" in df.columns:
            failed += int((df["status"] == "FAIL").sum())

    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"\nSaved output to {args.out}")
    if failed:
        print(f"\n{failed} data quality test(s) FAILED")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
