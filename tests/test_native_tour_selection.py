"""Offline contract for on-demand tours. No cockpit, solver, port or saves."""
import asyncio
from pathlib import Path
import sys
from unittest.mock import patch
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "native/runtime"))
import mission_tours as tours


class TourSelection(unittest.IsolatedAsyncioTestCase):
    async def test_one_worker_and_generation_fence(self):
        running = set()

        async def simulate(worker, *_):
            self.assertFalse(running)
            running.add(worker.family)
            worker.view = {"tour_generation": worker.family + "-survey", "active": True}
            worker.stamp = tours.time.monotonic()
            try:
                await asyncio.Event().wait()
            finally:
                running.remove(worker.family)

        with patch.object(tours.Worker, "run", simulate):
            fleet = tours.Fleet(Path("unused"), {"world_hash": "test"}, Path("unused"))
            try:
                self.assertFalse(fleet.worker_task)
                await fleet.prepare("harpie")
                await asyncio.sleep(0)
                self.assertEqual(running, {"harpie"})
                action = dict(family="harpie", mode="ride", serial=1, generation="old")
                self.assertFalse(fleet.exchange({"action": action}, True)["family"])
                action["generation"] = "harpie-survey"
                self.assertEqual(fleet.exchange({"action": action}, True)["mode"], "ride")
                await fleet.prepare("ricochet")
                self.assertEqual(running, {"harpie"})
                self.assertFalse(fleet.exchange({}, False)["family"])
                await fleet.prepare("ricochet")
                await asyncio.sleep(0)
                self.assertEqual(running, {"ricochet"})
                self.assertFalse(fleet.workers["harpie"].fresh())
                await fleet.prepare("")
                self.assertFalse(running)
            finally:
                await fleet.close()


if __name__ == "__main__":
    unittest.main()
