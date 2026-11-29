import unittest

from tool.audit_git import path_flags, content_flags


class AuditGitTests(unittest.TestCase):
    def test_actual_export_names_are_flagged(self):
        for path in ("bottleflip-feedback.json", "docs/bottleflip-backup.json",
                     "copies/bottleflip-backup-2026-11-29.json", "heap.hprof",
                     "local-evaluation/fixture.json"):
            self.assertEqual(path_flags(path), ["sensitive-filename"])
        self.assertEqual(path_flags("docs/v0.2.0-security-audit.md"), [])

    def test_tokens_are_classified_without_returning_their_value(self):
        token = b"ghp_" + b"x" * 36
        self.assertEqual(content_flags(token), ["provider-token"])
        self.assertEqual(content_flags(b"GITHUB_TOKEN = a reference"), [])
