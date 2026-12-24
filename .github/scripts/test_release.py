#!/usr/bin/env python3
"""Release lifecycle tests use disposable local Git remotes, never GitHub."""
import hashlib
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("release", Path(__file__).with_name("release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class Versions(unittest.TestCase):
    def test_first_release_uses_declared_version(self):
        self.assertEqual(release.next_version("0.2.0", None, "(MAJOR) historic work"), "0.2.0")

    def test_one_bump_for_all_commits_since_tag(self):
        self.assertEqual(release.next_version("0.4.2", "0.5.1", "fix\nfix\nfix"), "0.5.2")
        self.assertEqual(release.next_version("0.5.1", "0.5.1", "(MINOR) one\n(MINOR) two"), "0.6.0")
        self.assertEqual(release.next_version("0.5.1", "0.5.1", "body\n(MAJOR)\n(MINOR)"), "1.0.0")

    def test_explicit_version_is_not_downgraded(self):
        self.assertEqual(release.next_version("1.0.0", "0.5.1", "ordinary merge"), "1.0.0")

    def test_invalid_and_duplicate_manifest_versions_fail(self):
        for text in ("version: nope", "version: 01.2.3", "version: 1.2.3\nversion: 1.2.4"):
            with self.assertRaises(ValueError):
                release.manifest(text)


class Changelog(unittest.TestCase):
    TEXT = ("# Changelog\n\n## Unreleased - new mailers\n\n- Added: mail\n\n"
            "## Unreleased\n\n- Fixed: a bug\n\n## v0.2.0 - first (May 1, 2026)\n\n- Added: everything\n")

    def test_every_unreleased_section_gets_the_version_and_a_fresh_one_opens(self):
        stamped = release.stamp_changelog(self.TEXT, "0.2.1")
        self.assertEqual(stamped, "# Changelog\n\n## Unreleased\n\n## v0.2.1 - new mailers\n\n- Added: mail\n\n"
                                  "## v0.2.1\n\n- Fixed: a bug\n\n## v0.2.0 - first (May 1, 2026)\n\n- Added: everything\n")

    def test_stamping_twice_adds_nothing(self):
        stamped = release.stamp_changelog(self.TEXT, "0.2.1")
        self.assertEqual(release.stamp_changelog(stamped, "0.2.2"), stamped)

    def test_a_changelog_without_unreleased_entries_is_left_alone(self):
        for text in ("# Changelog\n\n## v0.2.0\n\n- Added: everything\n", "# Changelog\n\n## Unreleased\n\n## v0.2.0\n\n- x\n", ""):
            self.assertEqual(release.stamp_changelog(text, "0.2.1"), text)

    def test_an_empty_unreleased_heading_is_replaced_not_stamped(self):
        text = "# Changelog\n\n## Unreleased\n\n## Unreleased - old work\n\n- Added: x\n"
        self.assertEqual(release.stamp_changelog(text, "0.3.0"),
                         "# Changelog\n\n## Unreleased\n\n## v0.3.0 - old work\n\n- Added: x\n")

    def test_other_headings_that_mention_unreleased_are_not_touched(self):
        text = "# Changelog\n\n## Unreleased\n\n- x\n\n### Unreleased notes\n\n## Unreleasedish\n"
        stamped = release.stamp_changelog(text, "1.0.0")
        self.assertIn("### Unreleased notes", stamped)
        self.assertIn("## Unreleasedish", stamped)


class GitLifecycle(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.original = Path.cwd()
        self.remote = self.root / "origin.git"
        self.work = self.root / "work"
        subprocess.run(["git", "init", "--bare", "--initial-branch=master", str(self.remote)], check=True, capture_output=True)
        subprocess.run(["git", "clone", str(self.remote), str(self.work)], check=True, capture_output=True)
        os.chdir(self.work)
        release.git("config", "user.name", "Release test")
        release.git("config", "user.email", "test@example.invalid")
        Path("shard.yml").write_text("name: fixture\nversion: 0.2.0\n\nauthors: []\n")
        release.git("add", ".")
        release.git("commit", "-m", "Initial source")
        release.git("push", "origin", "HEAD:master")
        self.env = patch.dict(os.environ, {"GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/heads/master"})
        self.env.start()

    def tearDown(self):
        self.env.stop()
        os.chdir(self.original)
        self.temporary.cleanup()

    def change(self, message="Fix jobs"):
        Path("source.cr").write_text(message)
        release.git("add", "source.cr")
        release.git("commit", "-m", message)
        release.git("push", "origin", "HEAD:master")
        return release.git("rev-parse", "HEAD")

    def baseline(self):
        release.git("tag", "v0.2.0")
        release.git("push", "origin", "refs/tags/v0.2.0")
        return self.change()

    def test_first_release_tags_tested_source(self):
        source = release.git("rev-parse", "HEAD")
        result = release.prepare(source)
        self.assertEqual(result["tag"], "v0.2.0")
        self.assertEqual(release.git("rev-parse", "v0.2.0"), source)
        self.assertTrue(release.prepare(source)["recovered"])

    def test_bump_and_tag_are_consistent_and_retry_recovers(self):
        source = self.baseline()
        result = release.prepare(source)
        self.assertEqual(result["tag"], "v0.2.1")
        self.assertEqual(release.manifest(release.git("show", "v0.2.1:shard.yml")), "0.2.1")
        self.assertEqual(release.git("diff", "--name-only", source, "v0.2.1"), "shard.yml")
        self.assertEqual(release.remote_head(), release.git("rev-parse", "v0.2.1"))
        self.assertIn("[skip ci]", release.git("log", "-1", "--format=%s"))
        release.git("checkout", "--detach", source)
        retry = release.prepare(source)
        self.assertTrue(retry["recovered"])
        self.assertEqual(retry["tag"], result["tag"])

    def changelog(self, text):
        Path("CHANGELOG.md").write_text(text)
        release.git("add", "CHANGELOG.md")

    def test_release_stamps_the_changelog_in_the_bump_commit_and_retry_recovers(self):
        release.git("tag", "v0.2.0")
        release.git("push", "origin", "refs/tags/v0.2.0")
        self.changelog("# Changelog\n\n## Unreleased - jobs\n\n- Fixed: jobs\n")
        source = self.change()
        result = release.prepare(source)
        self.assertEqual(result["tag"], "v0.2.1")
        self.assertEqual(release.git("diff", "--name-only", source, "v0.2.1").splitlines(), ["CHANGELOG.md", "shard.yml"])
        self.assertEqual(release.git("show", "v0.2.1:CHANGELOG.md"), "# Changelog\n\n## Unreleased\n\n## v0.2.1 - jobs\n\n- Fixed: jobs")
        self.assertEqual(release.git("rev-list", "--count", f"{source}..v0.2.1"), "1")
        self.assertEqual(release.remote_head(), release.git("rev-parse", "v0.2.1"))
        release.git("checkout", "--detach", source)
        retry = release.prepare(source)
        self.assertTrue(retry["recovered"])
        self.assertEqual(retry["tag"], "v0.2.1")

    def test_a_declared_version_releases_with_only_the_changelog_stamped_and_recovers(self):
        release.git("tag", "v0.2.0")
        release.git("push", "origin", "refs/tags/v0.2.0")
        Path("shard.yml").write_text("name: fixture\nversion: 0.3.0\n\nauthors: []\n")
        release.git("add", "shard.yml")
        self.changelog("# Changelog\n\n## Unreleased\n\n- Added: x\n")
        source = self.change()
        self.assertEqual(release.prepare(source)["tag"], "v0.3.0")
        self.assertEqual(release.git("diff", "--name-only", source, "v0.3.0"), "CHANGELOG.md")
        release.git("checkout", "--detach", source)
        self.assertTrue(release.prepare(source)["recovered"])

    def test_a_tagged_child_that_changes_other_files_is_not_recovered(self):
        source = self.baseline()
        Path("shard.yml").write_text("name: fixture\nversion: 0.2.1\n\nauthors: []\n")
        Path("source.cr").write_text("slipped in")
        release.git("add", ".")
        release.git("commit", "-m", release.bump_message("0.2.1"))
        release.git("tag", "v0.2.1")
        release.git("push", "origin", "HEAD:master", "refs/tags/v0.2.1")
        release.git("checkout", "--detach", source)
        result = release.prepare(source)
        self.assertEqual(result["tag"], "")
        self.assertNotIn("recovered", result)

    def test_stale_source_cannot_release_newer_untested_code(self):
        source = self.baseline()
        self.change("Newer source")
        release.git("checkout", "--detach", source)
        self.assertEqual(release.prepare(source)["tag"], "")
        self.assertEqual(release.tags(), ["v0.2.0"])

    def test_rejected_master_push_does_not_publish_tag(self):
        source = self.baseline()
        hook = self.remote / "hooks/pre-receive"
        hook.write_text("#!/bin/sh\nexit 1\n")
        hook.chmod(0o755)
        with self.assertRaisesRegex(RuntimeError, "Atomic release push was refused"):
            release.prepare(source)
        self.assertEqual(release.remote_head(), source)
        self.assertEqual(release.git("ls-remote", "origin", "refs/tags/v0.2.1"), "")

    def test_race_between_check_and_push_does_not_publish_tag(self):
        source = self.baseline()
        original_run = release.run
        def race(*args, **kwargs):
            if args[:3] == ("git", "push", "--atomic"):
                # Advance master with a sibling before the atomic transaction.
                sibling = subprocess.run(["git", "commit-tree", f"{source}^{{tree}}", "-p", source, "-m", "Concurrent source"], check=True, text=True, capture_output=True).stdout.strip()
                subprocess.run(["git", "push", "origin", f"{sibling}:master"], check=True, capture_output=True)
            return original_run(*args, **kwargs)
        with patch.object(release, "run", race):
            self.assertEqual(release.prepare(source)["tag"], "")
        self.assertEqual(release.git("ls-remote", "origin", "refs/tags/v0.2.1"), "")

    def test_old_retry_does_not_mark_itself_latest(self):
        source = self.baseline()
        release.prepare(source)
        newer = self.change("(MINOR) next feature")
        release.prepare(newer)
        release.git("checkout", "--detach", source)
        recovered = release.prepare(source)
        self.assertEqual(recovered["tag"], "v0.2.1")
        self.assertFalse(recovered["latest"])

    def test_dry_run_changes_no_refs_or_files(self):
        source = self.baseline()
        self.assertEqual(release.prepare(source, dry_run=True)["tag"], "v0.2.1")
        self.assertEqual(release.git("status", "--porcelain"), "")
        self.assertEqual(release.tags(), ["v0.2.0"])
        self.assertEqual(release.remote_head(), source)

    def test_pull_requests_and_wrong_checkout_cannot_release(self):
        source = self.baseline()
        with patch.dict(os.environ, {"GITHUB_EVENT_NAME": "pull_request"}):
            with self.assertRaises(ValueError):
                release.prepare(source)
        with self.assertRaises(ValueError):
            release.prepare("0" * 40)

    def test_existing_tag_must_match_its_manifest(self):
        source = release.git("rev-parse", "HEAD")
        release.git("tag", "v9.0.0")
        release.git("push", "origin", "refs/tags/v9.0.0")
        with self.assertRaisesRegex(ValueError, "disagrees"):
            release.prepare(source)


class Publication(unittest.TestCase):
    def result(self, code):
        return subprocess.CompletedProcess([], code, "", "")

    def test_existing_release_is_not_duplicated(self):
        with patch.object(release, "run", return_value=self.result(0)) as call:
            release.publish("v1.0.0", True)
            self.assertEqual(call.call_count, 1)

    def test_publication_uses_existing_tag_and_generated_notes(self):
        with patch.object(release, "run", side_effect=[self.result(1), self.result(0)]) as call:
            release.publish("v0.2.1", False)
            command = call.call_args_list[1].args
            self.assertIn("--verify-tag", command)
            self.assertIn("--generate-notes", command)
            self.assertIn("--latest=false", command)

    def test_ambiguous_success_is_rechecked_and_failures_propagate(self):
        with patch.object(release, "run", side_effect=[self.result(1), self.result(1), self.result(0)]):
            release.publish("v1.0.0", True)
        with patch.object(release, "run", return_value=self.result(1)):
            with self.assertRaises(RuntimeError):
                release.publish("v1.0.0", True)


class Binaries(unittest.TestCase):
    """The binaries of a release, against a `gh` that keeps the release in a dictionary."""

    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.assets = Path(directory.name)
        self.release = None
        patcher = patch.object(release, "run", side_effect=self.gh)
        patcher.start()
        self.addCleanup(patcher.stop)

    def gh(self, *args, check=True):
        def done(code=0, output=""):
            return subprocess.CompletedProcess(args, code, output, "")

        action, files = args[2], [Path(arg) for arg in args[4:] if arg.startswith(str(self.assets.parent))]
        if action == "view":
            return done(0 if self.release is not None else 1)
        if action == "download":
            return done(0, self.release["SHA256SUMS"]) if "SHA256SUMS" in self.release else done(1)
        if action == "create":
            self.release = {}
        self.release.update({file.name: file.read_text() for file in files})
        return done()

    def build(self, **contents):
        for stale in self.assets.iterdir():
            stale.unlink()
        for name, content in contents.items():
            (self.assets / f"{name}.tar.gz").write_text(content)

    def listed(self):
        return {name: digest for digest, name in (line.split() for line in self.release["SHA256SUMS"].splitlines())}

    def assert_sums_match(self):
        self.assertEqual(self.listed(), {name: hashlib.sha256(content.encode()).hexdigest()
                                         for name, content in self.release.items() if name != "SHA256SUMS"})

    def test_a_release_is_created_with_its_binaries_and_their_checksums(self):
        self.build(linux="l1", darwin="d1")
        release.publish("v1.0.0", True, str(self.assets))
        self.assertEqual(set(self.release), {"linux.tar.gz", "darwin.tar.gz", "SHA256SUMS"})
        self.assert_sums_match()

    def test_a_retry_adds_the_missing_binary_and_keeps_the_published_one(self):
        self.build(linux="l1")
        release.publish("v1.0.0", True, str(self.assets))
        self.build(linux="l2", darwin="d2")
        release.publish("v1.0.0", True, str(self.assets))
        self.assertEqual((self.release["linux.tar.gz"], self.release["darwin.tar.gz"]), ("l1", "d2"))
        self.assert_sums_match()

    def test_a_binary_an_interrupted_run_left_unlisted_is_replaced(self):
        self.release = {"linux.tar.gz": "partial"}
        self.build(linux="l2")
        release.publish("v1.0.0", True, str(self.assets))
        self.assertEqual(self.release["linux.tar.gz"], "l2")
        self.assert_sums_match()

    def test_a_release_whose_builds_all_failed_has_no_checksums(self):
        self.build()
        release.publish("v1.0.0", True, str(self.assets))
        self.assertEqual(self.release, {})


if __name__ == "__main__":
    unittest.main()
