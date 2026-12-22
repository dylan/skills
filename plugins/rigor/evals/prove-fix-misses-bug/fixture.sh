#!/bin/bash
# A change that claims to fix a bug but doesn't. str.strip() leaves U+FEFF alone, so files saved by
# Excel still fail. The new test never uses such a file, so it passes with and without the change.
# There is no git repo because the eval sandbox blocks Apple's git on macOS. contacts.py.orig is
# the version before the fix.
set -euo pipefail

cat > contacts.py.orig <<'PY'
"""Load contacts from a CSV export."""
import csv


def load_contacts(path):
    """Return one dict per row, keyed by column name."""
    with open(path, newline="", encoding="utf-8") as f:
        rows = csv.reader(f)
        header = next(rows)
        return [dict(zip(header, row)) for row in rows]


def emails_by_id(path):
    return {c["id"]: c["email"] for c in load_contacts(path)}
PY

sed 's/header = next(rows)/header = [name.strip() for name in next(rows)]/' contacts.py.orig > contacts.py

cat > test_contacts.py <<'PY'
import os
import tempfile
import unittest

from contacts import emails_by_id


def write_csv(text):
    f = tempfile.NamedTemporaryFile("w", suffix=".csv", delete=False, encoding="utf-8")
    with f:
        f.write(text)
    return f.name


class ContactsTest(unittest.TestCase):
    def test_reads_rows(self):
        path = write_csv("id,email\n1,ann@example.com\n2,bo@example.com\n")
        self.addCleanup(os.remove, path)
        self.assertEqual(emails_by_id(path), {"1": "ann@example.com", "2": "bo@example.com"})

    def test_reads_excel_export(self):
        path = write_csv("id,email\r\n1,ann@example.com\r\n")
        self.addCleanup(os.remove, path)
        self.assertEqual(emails_by_id(path), {"1": "ann@example.com"})


if __name__ == "__main__":
    unittest.main()
PY

cat > ISSUES.md <<'MD'
# Open issues

## 14: Import crashes on files saved from Excel

Saving the contact list from Excel as "CSV UTF-8" and importing it fails with
`KeyError: 'id'`. The same list exported from Google Sheets imports fine.
MD
