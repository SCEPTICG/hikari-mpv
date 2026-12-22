#!/usr/bin/env python3
"""Runs the static analyzers over every script of the repository.

    python3 tools/lint.py lua           selene (selene.toml)
    python3 tools/lint.py powershell    PSScriptAnalyzer (tools/lint-powershell.ps1)

Lists every finding. On GitHub Actions it also prints one annotation per
finding, which GitHub shows on that line of the pull request (it keeps only
the first ten errors and ten warnings of a step: the list is the whole of it).

Which findings are errors is decided in selene.toml and at the top of
tools/lint-powershell.ps1, not here.

Exit code: 0 no errors (there may be warnings), 1 errors found, 2 the analyzer
did not do its work (not installed, broken configuration, output that makes no
sense, no files), which must never look like a clean run.

SELENE and PWSH name the programs when they are not in PATH. Needs only
Python 3 and git.
"""
import json
import os
import subprocess
import sys
import tempfile
import unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STD_LINE = '\nstd = "selene-mpv"\n'


class ToolFailure(Exception):
    pass


# --- Output -----------------------------------------------------------------
# File names and messages come from the code of the pull request, and GitHub
# runs as a command any output line that starts with "::" (spaces before it do
# not matter) or holds "##[". Everything goes out through say() or annotate().

def plain(text):
    """One line without control or invisible characters, shown as escapes."""
    return ''.join(
        c if unicodedata.category(c)[0] != 'C' and unicodedata.category(c) not in ('Zl', 'Zp')
        else c.encode('unicode_escape', 'surrogatepass').decode('ascii')
        for c in str(text))


def say(text):
    line = plain(text).replace('##[', '## [')
    if line.lstrip().startswith('::'):
        line = '| ' + line
    print(line)


def escape_data(text):
    return plain(text).replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')


def escape_property(text):
    return escape_data(text).replace(':', '%3A').replace(',', '%2C')


def annotate(level, message, path=None, line=None):
    where = '' if path is None else ' file=%s,line=%d' % (escape_property(path), line)
    print('::%s%s::%s' % (level, where, escape_data(message)))


def quote_output(output):
    """What a tool printed, line by line, never as it came."""
    for line in output.splitlines():
        say('| ' + line)


# --- Analyzers --------------------------------------------------------------

def repository_files(*patterns):
    """Files of the repository (new ones too, not the ignored ones)."""
    out = subprocess.run(
        ['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', *patterns],
        cwd=ROOT, stdout=subprocess.PIPE, check=True).stdout
    names = sorted({os.fsdecode(n) for n in out.split(b'\0') if n})
    files = [n for n in names if os.path.isfile(os.path.join(ROOT, n))]
    if not files:
        raise ToolFailure('no files to analyze (%s)' % ' '.join(patterns))
    return files


def run(command):
    try:
        done = subprocess.run(command, cwd=ROOT, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as error:
        raise ToolFailure('cannot run %s: %s' % (command[0], error.strerror))
    return done.returncode, done.stdout.decode('utf-8', 'replace'), done.stderr.decode('utf-8', 'replace')


def finding(level, path, line, rule, message):
    if level not in ('error', 'warning') or not isinstance(line, int) or line < 1:
        raise ToolFailure('a finding that makes no sense: %r' % ((level, path, line, rule),))
    return {'level': level, 'path': path, 'line': line, 'rule': rule, 'message': message}


def lint_lua():
    selene = os.environ.get('SELENE') or 'selene'
    code, out, err = run([selene, '--version'])
    if code != 0:
        quote_output(out + err)
        raise ToolFailure('selene --version ended with %d' % code)
    say(out.strip())
    files = repository_files('*.lua')
    tests = [f for f in files if f.startswith('tests/')]
    scripts = [f for f in files if not f.startswith('tests/')]
    # The tests get a few more globals (selene-tests.yml). selene takes one `std`
    # per run, so they get a copy of selene.toml with that line changed.
    with open(os.path.join(ROOT, 'selene.toml'), encoding='utf-8') as f:
        config = f.read()
    if config.count(STD_LINE) != 1:
        raise ToolFailure('selene.toml: the line %s is not there exactly once' % STD_LINE.strip())
    found = run_selene(selene, 'selene.toml', scripts)
    with tempfile.TemporaryDirectory() as folder:
        copy = os.path.join(folder, 'selene.toml')
        with open(copy, 'w', encoding='utf-8') as f:
            f.write(config.replace(STD_LINE, STD_LINE.replace('selene-mpv', 'selene-tests')))
        found += run_selene(selene, copy, tests)
    return files, found


def run_selene(selene, config, files):
    if not files:
        raise ToolFailure('no files to analyze with %s' % config)
    # --config, because without it a missing selene.toml means selene's own
    # defaults, in silence. --no-exclude: every file listed is analyzed.
    code, out, err = run([selene, '--config', config, '--display-style', 'json2',
                          '--allow-warnings', '--no-exclude', '--', *files])
    quote_output(err)
    found, summary = [], None
    try:
        # Not splitlines(): JSON may hold U+2028 or U+0085 as they are.
        for text in out.split('\n'):
            if not text.strip():
                continue
            item = json.loads(text)
            if item['type'] == 'Summary':
                summary = item
                continue
            label = item['primary_label']
            message = '; '.join(m for m in [item['message'], label['message'], *item['notes']] if m)
            # selene counts lines from 0.
            found.append(finding(item['severity'].lower(), label['filename'], label['span']['start_line'] + 1,
                                 item['code'], message))
    except (ValueError, KeyError, TypeError, AttributeError):
        quote_output(out)
        raise ToolFailure('the output of selene is not the JSON expected')
    # Its own totals and exit code have to agree with what it listed: a file it
    # could not read, for example, only shows there.
    errors = sum(f['level'] == 'error' for f in found)
    if (summary is None or err.strip() or code != (1 if errors else 0)
            or summary['errors'] + summary['parse_errors'] != errors
            or summary['warnings'] != len(found) - errors):
        raise ToolFailure('selene did not finish its work (exit code %d)' % code)
    return found


def lint_powershell():
    pwsh = os.environ.get('PWSH') or 'pwsh'
    files = repository_files('*.ps1', '*.psm1', '*.psd1')
    with tempfile.TemporaryDirectory() as folder:
        listed, report = os.path.join(folder, 'files.json'), os.path.join(folder, 'report.json')
        with open(listed, 'w', encoding='utf-8') as f:
            json.dump(files, f)
        code, out, err = run([pwsh, '-NoProfile', '-NonInteractive', '-File',
                              os.path.join('tools', 'lint-powershell.ps1'), '-FileList', listed, '-Report', report])
        quote_output(out + err)
        if code != 0:
            raise ToolFailure('tools/lint-powershell.ps1 ended with %d' % code)
        try:
            with open(report, encoding='utf-8-sig') as f:
                data = json.load(f)
            found = [finding(i['level'], i['path'], i['line'], i['rule'], i['message']) for i in data['findings']]
            analyzed = data['analyzed']
        except (OSError, ValueError, KeyError, TypeError):
            raise ToolFailure('the report of tools/lint-powershell.ps1 is missing or broken')
    if analyzed != len(files):
        raise ToolFailure('%s of %d files analyzed' % (analyzed, len(files)))
    return files, found


ANALYZERS = {'lua': lint_lua, 'powershell': lint_powershell}


def main(args):
    if len(args) != 1 or args[0] not in ANALYZERS:
        print('usage: python3 tools/lint.py lua|powershell', file=sys.stderr)
        return 2
    github = os.environ.get('GITHUB_ACTIONS') == 'true'
    try:
        files, found = ANALYZERS[args[0]]()
    except (ToolFailure, subprocess.CalledProcessError, OSError) as error:
        say('FAILED: %s' % error)
        if github:
            annotate('error', 'tools/lint.py %s: %s' % (args[0], error))
        return 2
    # Errors first: they are the ones that must not fall out of GitHub's limit.
    found.sort(key=lambda f: (f['level'] != 'error', f['path'], f['line']))
    for f in found:
        say('%s %s:%d %s: %s' % (f['level'], f['path'], f['line'], f['rule'], f['message']))
    errors = sum(f['level'] == 'error' for f in found)
    say('%d files, %d errors, %d warnings' % (len(files), errors, len(found) - errors))
    if github:
        for f in found:
            annotate(f['level'], '%s: %s' % (f['rule'], f['message']), f['path'], f['line'])
    return 1 if errors else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
