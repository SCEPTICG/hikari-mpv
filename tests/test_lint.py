"""Tests of tools/lint.py with stand-ins for selene and PowerShell:
    python3 tests/test_lint.py
A pull request chooses the file names and the code the messages quote: nothing
of it may reach the output as a GitHub command. And an analyzer that did not do
its work must never look like a clean run.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAKE = """#!%s
import json, os, sys
if '--version' in sys.argv:
    print('selene 0.0.0')
    sys.exit(0)
if '--config' in sys.argv and not any(a.startswith('tests/') for a in sys.argv):
    # selene runs twice: nothing wrong in the scripts, the case is in the tests.
    print('{"type": "Summary", "errors": 0, "warnings": 0, "parse_errors": 0}')
    sys.exit(0)
sys.stdout.write(os.environ['FAKE_OUT'])
sys.stderr.write(os.environ['FAKE_ERR'])
if '-Report' in sys.argv and os.environ['FAKE_REPORT']:
    listed = json.load(open(sys.argv[sys.argv.index('-FileList') + 1]))
    report = os.environ['FAKE_REPORT'].replace('"ALL"', str(len(listed)))
    open(sys.argv[sys.argv.index('-Report') + 1], 'w').write(report)
sys.exit(int(os.environ['FAKE_CODE']))
""" % sys.executable


def diagnostic(severity='Warning', path='tests/a.lua', line=0, message='text', code='some_lint', notes=()):
    span = {'start': 0, 'start_line': line, 'start_column': 0, 'end': 1, 'end_line': line, 'end_column': 1}
    return json.dumps({'type': 'Diagnostic', 'severity': severity, 'code': code, 'message': message,
                       'primary_label': {'filename': path, 'span': span, 'message': ''},
                       'notes': list(notes), 'secondary_labels': []})


def summary(errors=0, warnings=0, parse_errors=0):
    return json.dumps({'type': 'Summary', 'errors': errors, 'warnings': warnings, 'parse_errors': parse_errors})


def commands(output):
    """The lines GitHub would run: "::name...::" at the start, or "##[" anywhere."""
    return [line for line in re.split(r'[\r\n]', output) if line.lstrip().startswith('::') or '##[' in line]


class Lint(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.fake = os.path.join(folder.name, 'fake')
        with open(self.fake, 'w', encoding='utf-8') as f:
            f.write(FAKE)
        os.chmod(self.fake, 0o755)

    def lint(self, what='lua', out='', err='', code=0, report='', program=None, github='true'):
        env = dict(os.environ, SELENE=program or self.fake, PWSH=program or self.fake, GITHUB_ACTIONS=github,
                   FAKE_OUT=out, FAKE_ERR=err, FAKE_CODE=str(code), FAKE_REPORT=report, PYTHONIOENCODING='utf-8')
        done = subprocess.run([sys.executable, os.path.join(ROOT, 'tools', 'lint.py'), what],
                              env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(done.stderr, b'')
        return done.returncode, done.stdout.decode('utf-8')

    def assert_failure(self, result):
        code, out = result
        self.assertEqual(code, 2, out)
        self.assertEqual(len(commands(out)), 1, out)
        self.assertTrue(commands(out)[0].startswith('::error::tools/lint.py '), out)

    def test_clean(self):
        code, out = self.lint(out=summary() + '\n')
        self.assertEqual((code, commands(out)), (0, []))
        self.assertIn(' 0 errors, 0 warnings', out)

    def test_warnings_pass_and_errors_do_not(self):
        code, out = self.lint(out=diagnostic(line=6) + '\n' + summary(warnings=1) + '\n')
        self.assertEqual(code, 0)
        self.assertIn('warning tests/a.lua:7 some_lint: text\n', out)
        self.assertEqual(commands(out), ['::warning file=tests/a.lua,line=7::some_lint: text'])
        code, out = self.lint(out='\n'.join([diagnostic(), diagnostic('Error', line=2, notes=['why']),
                                             summary(errors=1, warnings=1)]), code=1)
        self.assertEqual(code, 1)
        self.assertEqual(commands(out), ['::error file=tests/a.lua,line=3::some_lint: text; why',
                                         '::warning file=tests/a.lua,line=1::some_lint: text'])

    def test_no_annotations_outside_github(self):
        out = self.lint(out=diagnostic() + '\n' + summary(warnings=1), github='')[1]
        self.assertEqual(commands(out), [])

    def test_hostile_text(self):
        for bad in ('x\n::add-mask::a', 'x\r::error::a', '::stop-commands::a', ' \t::error::a', '##[error]a',
                    'x ##[add-matcher]a', '\u2028::error::a', '\x85::error::a', '\x1b[2K::error::a',
                    '%0A::error::a', '\udcff::error::a'):
            for level in ('Warning', 'Error'):
                with self.subTest(bad=bad, level=level):
                    errors = int(level == 'Error')
                    code, out = self.lint(code=errors, out='\n'.join([
                        diagnostic(level, path=bad + ',line=9::b.lua', message=bad, code=bad, notes=[bad]),
                        summary(errors=errors, warnings=1 - errors)]))
                    self.assertEqual(code, errors, out)
                    found = commands(out)
                    self.assertEqual(len(found), 1, out)
                    # One command, with the file and the line it should have.
                    where = re.match(r'::%s file=([^:,\r\n]*),line=1::' % level.lower(), found[0])
                    self.assertIsNotNone(where, out)
                    self.assertTrue(where.group(1).endswith('%2Cline=9%3A%3Ab.lua'), out)
                    self.assertNotIn('\x1b', out)
                    self.assertNotRegex(found[0], '%(?!25|3A|2C)')

    def test_line_separators_inside_the_json(self):
        # selene writes them as they are, not as \\u escapes.
        for bad in ('\u2028', '\u2029', '\x85'):
            with self.subTest(bad=ascii(bad)):
                text = diagnostic(message='a@::error::b').replace('@', bad)
                self.assertIn(bad, text)
                code, out = self.lint(out=text + '\n\n' + summary(warnings=1) + '\n')
                self.assertEqual(code, 0, out)
                self.assertEqual(commands(out), ['::warning file=tests/a.lua,line=1::some_lint: a%s::error::b'
                                                 % bad.encode('unicode_escape').decode()])

    def test_hostile_tool_output(self):
        for bad in ('::error::a\n', '  ::add-mask::a\r::error::b\n', 'x ##[error]a\n'):
            with self.subTest(bad=bad):
                self.assert_failure(self.lint(out=bad, err=bad, code=1))
                self.assert_failure(self.lint('powershell', out=bad, err=bad, code=1))

    def test_selene_did_not_work(self):
        warning = diagnostic()
        for name, case in {
                'no output': {}, 'broken configuration': {'err': 'ERROR: Config file\n', 'code': 1},
                'not JSON': {'out': 'Results:\n'}, 'JSON of something else': {'out': '[]\n'},
                'no summary': {'out': warning}, 'a finding missing': {'out': summary(warnings=1)},
                'a file it could not read': {'out': summary(errors=1), 'code': 1},
                'exit code of an error without one': {'out': warning + '\n' + summary(warnings=1), 'code': 1},
                'exit code 0 with an error': {'out': diagnostic('Error') + '\n' + summary(errors=1)},
                'complaints': {'out': summary(), 'err': 'unknown lua version\n'},
                'unknown severity': {'out': diagnostic('Help') + '\n' + summary(warnings=1)},
                'killed': {'out': summary(), 'code': 101}}.items():
            with self.subTest(name):
                self.assert_failure(self.lint(**case))

    def test_not_installed(self):
        self.assert_failure(self.lint(program='/nonexistent/program'))
        self.assert_failure(self.lint('powershell', program='/nonexistent/program'))

    def test_powershell(self):
        item = {'level': 'error', 'path': 'install/hikari.ps1', 'line': 3, 'rule': 'PSRule', 'message': 'a\n::error::b'}
        code, out = self.lint('powershell', report=json.dumps({'analyzed': 'ALL', 'findings': [item]}))
        self.assertEqual(code, 1, out)
        self.assertEqual(commands(out), ['::error file=install/hikari.ps1,line=3::PSRule: a\\n::error::b'])
        self.assertEqual(self.lint('powershell', report='{"analyzed": "ALL", "findings": []}')[0], 0)

    def test_powershell_did_not_work(self):
        good = '{"analyzed": "ALL", "findings": []}'
        for name, case in {
                'no report': {}, 'exit code': {'report': good, 'code': 1}, 'not JSON': {'report': '{'},
                'files missing': {'report': '{"analyzed": 0, "findings": []}'},
                'something else': {'report': '{"analyzed": "ALL"}'},
                'a finding without a line': {'report': json.dumps({'analyzed': 'ALL', 'findings': [
                    {'level': 'error', 'path': 'a', 'line': None, 'rule': 'b', 'message': 'c'}]})}}.items():
            with self.subTest(name):
                self.assert_failure(self.lint('powershell', **case))

    def test_no_files(self):
        sys.path.insert(0, os.path.join(ROOT, 'tools'))
        self.addCleanup(sys.path.remove, os.path.join(ROOT, 'tools'))
        sys.dont_write_bytecode = True
        import lint
        with self.assertRaises(lint.ToolFailure):
            lint.repository_files('*.no-such-extension')


if __name__ == '__main__':
    unittest.main()
