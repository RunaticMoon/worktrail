#!/bin/bash
# Verifies the fake-audio meeting check script itself: shell syntax, the
# synthesized/fixture audio path through actual transcription/save/reopen and
# error-guidance scenarios, and the pass/fail/not_run JSON distinction.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
run_script="$repo_root/scripts/maclab/run-meeting-fake-audio-check.sh"
test -f "$run_script"
bash -n "$run_script"
echo 'PASS: shell syntax check for run-meeting-fake-audio-check.sh'

check_dir="$(mktemp -d "${TMPDIR:-/tmp}/worklog-fake-audio-test.XXXXXX")"
cleanup() {
    python3 - "$check_dir" <<'PY'
import pathlib, shutil, sys
folder = pathlib.Path(sys.argv[1])
if folder.name.startswith('worklog-fake-audio-test.') and folder.is_dir():
    shutil.rmtree(folder)
PY
}
trap cleanup EXIT

result_json="$check_dir/result.json"
set +e
bash "$run_script" --output "$result_json"
run_status=$?
set -e

if [[ "$(uname -s)" != Darwin ]] || (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
    echo 'SKIP: fake-audio pipeline verification requires macOS 26 or newer.'
    exit 77
fi
[[ "$run_status" -eq 0 ]] || { echo "FAIL: run-meeting-fake-audio-check.sh exited $run_status" >&2; exit 1; }
[[ -s "$result_json" ]] || { echo 'FAIL: result JSON was not written' >&2; exit 1; }

python3 - "$result_json" <<'PY'
import json, pathlib, sys
report = json.loads(pathlib.Path(sys.argv[1]).read_text())
assert report['schemaVersion'] == 1
assert report['screenRequired'] is False
fixture = report['audioFixture']
assert fixture['source'] in ('synthesized-yuna', 'generated-tone-fixture', 'provided-fixture')
assert fixture['durationSeconds'] and fixture['durationSeconds'] > 0
results = report['results']
assert results, 'results must not be empty'
allowed = {'passed', 'failed', 'not_run'}
for item in results:
    assert item['status'] in allowed, item
    assert item['id'] and item['title'] and item['detail'], item
passed = [item for item in results if item['status'] == 'passed']
failed = [item for item in results if item['status'] == 'failed']
not_run = [item for item in results if item['status'] == 'not_run']
assert passed and not failed and not_run, (len(passed), len(failed), len(not_run))
summary = report['summary']
assert summary['passed'] == len(passed)
assert summary['failed'] == len(failed)
assert summary['notRun'] == len(not_run)
assert summary['total'] == len(results)
assert summary['passed'] + summary['failed'] + summary['notRun'] == summary['total']
assert summary['passed'] < summary['total'], 'not_run items must not count as passed'
by_id = {item['id']: item for item in results}
for required in (
    'fake-voice-fixture',
    'post-recording-transcribe-save-reopen',
    'refined-failure-guidance-retry',
    'diarization-failure-guidance-retry',
    'missing-original-guidance-recovery',
):
    assert by_id[required]['status'] == 'passed', by_id.get(required)
manual = report['remainingManualChecks']
assert manual, 'remainingManualChecks must be present'
manual_ids = {item['id'] for item in manual}
assert 'manual-real-microphone-recording' in manual_ids
for item in manual:
    assert item['status'] == 'not_run' and item['reason'], item
    assert item['id'] in by_id and by_id[item['id']]['status'] == 'not_run'
    assert by_id[item['id']].get('manual') is True
print('PASS: fake-audio pipeline, error guidance and pass/not_run JSON distinction verified')
PY

# A deliberately missing fixture must be a failure, not a silent pass or a not_run
# item counted as success. The compiled harness is reused, so this path is quick.
bad_json="$check_dir/missing-audio.json"
set +e
bash "$run_script" --output "$bad_json" --audio "$check_dir/does-not-exist.wav" > "$check_dir/missing-audio.out" 2>&1
bad_status=$?
set -e
[[ "$bad_status" -ne 0 ]] || { echo 'FAIL: missing fixture must fail' >&2; exit 1; }
python3 - "$bad_json" <<'PY'
import json, pathlib, sys
report = json.loads(pathlib.Path(sys.argv[1]).read_text())
results = report['results']
by_id = {item['id']: item for item in results}
assert by_id['fake-voice-fixture']['status'] == 'failed', by_id['fake-voice-fixture']
assert by_id['post-recording-transcribe-save-reopen']['status'] == 'not_run'
assert report['summary']['failed'] == 1
assert report['summary']['passed'] == 0
assert report['summary']['notRun'] == report['summary']['total'] - 1
assert report['summary']['passed'] < report['summary']['total']
assert report['remainingManualChecks']
print('PASS: failed fixture and dependent not_run results are distinct and never counted as passed')
PY

echo 'PASS: test-meeting-fake-audio-check.sh completed'
