"""Release checks tie the archive digest to successful scans of the file and its contents."""
from copy import deepcopy
from hashlib import sha256
import importlib.util
import json
from pathlib import Path
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('publisher', ROOT / 'scripts/publish-native-release.py')
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)
scratch = ROOT / 'test-output'
scratch.mkdir(exist_ok=True)

with tempfile.TemporaryDirectory(dir=scratch) as directory:
    folder = Path(directory)
    archive = folder / 'fixture.zip'
    archive.write_bytes(b'model hotloader fixture')
    scanned = 'copies/fixture.zip'
    results = dict(scanner='MpCmdRun.exe', clean=True, detections=[],
                   files=[dict(file=scanned, clean=True, exit=0, sha256=sha256(archive.read_bytes()).hexdigest())],
                   trees=[dict(archive=scanned, clean=True, exit=0, file_count=1, detected_files=[])])
    report = folder / 'scan.json'

    def submit(value):
        report.write_text(json.dumps(value), encoding='utf8')
        publisher.verify_scans(report, [archive])

    def refused(value):
        try:
            submit(value)
        except SystemExit:
            return
        raise AssertionError('Incorrectly accepted scan results')

    submit(results)
    for section, key, value in [('files', 'clean', False), ('files', 'exit', 2), ('trees', 'file_count', 0),
                                ('trees', 'exit', 1), ('trees', 'detected_files', ['test']),
                                ('trees', 'clean', False), ('trees', 'archive', 'another.zip')]:
        change = deepcopy(results)
        change[section][0][key] = value
        refused(change)
    for field, value in [('scanner', 'different'), ('clean', False), ('detections', ['test']), ('trees', [])]:
        refused(dict(results, **{field: value}))
    archive.write_bytes(b'changed after checking')
    refused(results)

print('PASS: missing, stale and incomplete Defender results stop publication')
