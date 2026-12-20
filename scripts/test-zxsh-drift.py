import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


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
