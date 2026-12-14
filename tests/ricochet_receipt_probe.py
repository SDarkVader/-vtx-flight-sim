"""Check Ricochet pilot command time against a water worker that advances before status."""
import asyncio
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "native" / "runtime"), os.environ.get("VTX_QA_SRC", str(ROOT / "src"))]

from fastapi import HTTPException
from vtx.harbour_session import HarbourSession
import boat_mission as helm


class SteppingWorker:
    generation = "test-generation"

    def __init__(self, gap):
        self.gap = gap
        self.step = 11833
        self.command = {"throttle": 0.2}
        self.journal = []

    def request(self, action, body=None):
        if action == "command":
            assert body["boatId"] == "ricochet-airport"
            self.journal.append((self.step, body))
            self.command.update(body["command"])
        else:
            assert action == "status"
        boat = dict(id="ricochet-airport", profile_id=helm.PROFILES[0], dockedAt=None, crashed=False,
                    capsized=False, command=self.command.copy(), heading_rad=0., speed_mps=4., fuel_kg=8.,
                    control_surfaces={}, surface_limits={})
        snapshot = dict(selectedId=boat["id"], boats=[boat], t_s=self.step / 100.)
        if action == "command":
            self.step += self.gap
        return snapshot


async def check(directory, gap):
    session = HarbourSession(directory)
    worker = session.worker = SteppingWorker(gap)
    lab = SimpleNamespace(world=SimpleNamespace(harbour=True, seed=41031), harbour_session=session,
                          active=False, recovery_blocked=False)
    simulator = SimpleNamespace(get_lab=lambda: lab)
    controller = simulator.native_helm = helm.Helm(simulator)
    run = controller.run = helm.Run(worker.generation, "ricochet-airport", helm.PROFILES[0], "colin", "qa-run")
    request = dict(run_id=run.run_id, authority_revision=0, sequence=0, throttle=0.6)
    receipt = await helm.pilot(simulator, request)
    observed = await helm.observe(simulator)
    assert receipt["t_s"] == worker.journal[0][0] / 100., (gap, receipt)
    assert observed["t_s"] == (11833 + gap) / 100.
    assert observed["control_sequence"] == receipt["control_sequence"] == 0
    assert observed["command"] == receipt["command"] == {"throttle": 0.6}

    # A rejected duplicate cannot advance either the sequence or the journal.
    try:
        await helm.pilot(simulator, request)
    except HTTPException as exc:
        assert exc.status_code == 409
    else:
        raise AssertionError("Duplicate pilot command accepted")
    assert len(worker.journal) == 1 and run.sequence == 0

    # Manual commands retain the standard full status envelope.
    identity = dict(boatId=run.boat_id, profile=run.profile, generation=run.generation, run_id=run.run_id)
    await controller.exchange(dict(identity, action="authority", authority="manual", authority_revision=0))
    manual = await controller.exchange(dict(identity, action="command", sequence=1,
                                            authority_revision=1, command={"throttle": 0.3}))
    assert manual["initialized"] and manual["generation"] == run.generation
    assert manual["t_s"] == worker.step / 100. and len(worker.journal) == 2
    assert helm._selected(manual)["command"] == {"throttle": 0.3}


if __name__ == "__main__":
    with TemporaryDirectory(prefix="ricochet-receipt-") as folder:
        for ticks in (1, 8, 0):
            asyncio.run(check(folder, ticks))
    print("PASS Ricochet same-step receipts, duplicate rejection and manual status")
