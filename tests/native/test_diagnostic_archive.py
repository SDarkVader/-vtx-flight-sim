"""Classification follows recorded sessions without changing their evidence files."""
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "native/runtime"))
import flight_archive as archive


def test_reopened_archive_and_run_isolation(tmp_path):
    previous, current = (tmp_path / (char * 32) for char in "ab")
    previous.mkdir()
    current.mkdir()
    archive.mark_reviewed(previous, "same-run", False)
    assert not list(previous.iterdir())
    for _ in range(2):
        archive.mark_reviewed(previous, "same-run", True)
    marker, = previous.iterdir()
    assert marker.stat().st_size == 0
    rows = [dict(source=previous.name, run_id="same-run"),
            dict(source="current", run_id="same-run"),
            dict(source=previous.name, run_id="other-run")]
    archive.classify_records(current, rows)
    assert [row.get("engineering_only", False) for row in rows] == [True, False, False]


def test_invalid_marker_refuses_diagnostics(tmp_path):
    marker = archive.review_marker(tmp_path, "../bad-id")
    assert marker.parent == tmp_path
    marker.mkdir()
    with pytest.raises(OSError):
        archive.mark_reviewed(tmp_path, "../bad-id", True)
    assert archive.reviewed(tmp_path, "../bad-id")
