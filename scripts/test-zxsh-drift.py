import contextlib
import io
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


class DistancePolicyTest(unittest.TestCase):
    def test_without_git(self) -> None:
        check = runpy.run_path(str(Path(__file__).with_name('zxsh-drift.py')))['check_distance']
        repo = Path.cwd()
        pin, upstream = 'a' * 40, 'b' * 40
        for ancestor, count, status, output in (
            (pin, 0, 0, ' 0 commits'),
            (pin, 249, 0, ' 249 commits'),
            (pin, 250, 1, 'review threshold reached'),
            (upstream, 0, 1, 'not an ancestor'),
        ):
            with self.subTest(ancestor=ancestor, count=count):
                replies = {
                    ('rev-parse', '--verify', '--end-of-options', 'base^{commit}'): pin,
                    ('rev-parse', '--verify', '--end-of-options', 'head^{commit}'): upstream,
                    ('merge-base', pin, upstream): ancestor,
                    ('rev-list', '--count', f'{pin}..{upstream}'): str(count),
                }

                def command(args: list[str], *, cwd: Path, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
                    self.assertIsNone(input_text)
                    self.assertEqual(args[:3], ['git', '-C', str(repo)])
                    return subprocess.CompletedProcess(args, 0, replies[tuple(args[3:])] + '\n', '')

                log = io.StringIO()
                with patch.dict(check.__globals__, XSH_REPO=repo, command=command), \
                        contextlib.redirect_stdout(log), contextlib.redirect_stderr(log):
                    try:
                        actual = check('base', 'head')
                    except SystemExit as error:
                        actual = error.code
                self.assertEqual(actual, status)
                self.assertIn(output, log.getvalue())


class DistanceTest(unittest.TestCase):
    def test_review_boundary(self) -> None:
        with tempfile.TemporaryDirectory() as repo:
            git = ['git', '-C', repo]
            subprocess.run([*git, 'init', '-q'], check=True)
            history = ''.join(
                f'commit refs/heads/upstream\ncommitter Test <test@example.org> {1000000000 + i} +0000\ndata 1\nx\n\n'
                for i in range(251)
            )
            subprocess.run([*git, 'fast-import', '--quiet'], input=history, text=True, check=True)
            for base, head, status, output in (
                ('upstream', 'upstream', 0, ' 0 commits'),
                ('upstream~249', 'upstream', 0, ' 249 commits'),
                ('upstream~250', 'upstream', 1, 'review threshold reached'),
                ('upstream', 'upstream~1', 1, 'not an ancestor'),
                ('missing', 'upstream', 1, 'not a commit'),
            ):
                with self.subTest(base=base, head=head):
                    result = subprocess.run(
                        [sys.executable, '-I', Path(__file__).with_name('zxsh-drift.py'),
                         '--check-distance', '--base', base, '--head', head],
                        env={**os.environ, 'XSH_REPO': repo}, capture_output=True, text=True, timeout=10,
                    )
                    self.assertEqual(result.returncode, status, result.stderr)
                    self.assertIn(output, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
