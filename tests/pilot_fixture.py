import asyncio
import os
from functools import wraps
from secrets import token_hex

import pilot_boundary


def secure(simulator, send):
    cockpit = os.environ["VTX_CLOUD_ACCESS_TOKEN"]
    pilot, developer, worker, other = (token_hex(32) for _ in range(4))
    original = simulator.invalidate_pilot
    # Gate the real inner dispatch, leaving the production lock and endpoints intact.
    pending = None
    dispatched = 0

    @simulator.app.middleware("http")
    async def count_actions(req, next_call):
        nonlocal dispatched
        if req.url.path == "/api/action":
            dispatched += 1
            if pending is not None:
                await pending()
        return await next_call(req)

    boundary = pilot_boundary.install(simulator, cockpit, pilot, developer)
    diagnostics = "/api/native/diagnostics"

    async def contend(first, second):
        """Start the competing request inside dispatch or seat invalidation."""
        nonlocal pending
        entered = asyncio.Event()
        started = asyncio.Event()
        release = asyncio.Event()

        async def gate():
            assert boundary.lock.locked()
            entered.set()
            await release.wait()

        async def rival():
            started.set()
            return await second()

        async def invalidate():
            await gate()
            await original()

        pending = gate
        boundary.invalidate = invalidate
        try:
            async with asyncio.timeout(10), asyncio.TaskGroup() as group:
                first_task = group.create_task(first())
                await entered.wait()
                other_task = group.create_task(rival())
                await started.wait()
                # The rival ran until its first suspension. It cannot have
                # completed validation while the first operation is in flight.
                assert not other_task.done() and boundary.lock.locked()
                release.set()
            return first_task.result()
        finally:
            boundary.invalidate = original
            pending = None
    routes = {"/api/pilot/status", "/api/pilot/handover",
              "/api/action", "/api/observe"}
    app_ref = None

    @wraps(original)
    async def invalidate_pilot():
        assert app_ref is not None
        auth = {"token": pilot, "client": worker}
        before = await send(app_ref, "/api/pilot/status", **auth)
        run_id = before["run_id"]
        path = diagnostics
        entry = {"run_id": run_id, "inspect": True}
        for token in (pilot, cockpit):
            await send(app_ref, path, entry, 403, token=token, client=worker)
        prior = dispatched
        stale = dict(authority="colin", expected_run_id=run_id, pilot_run_id=run_id,
                     pilot_epoch=before["pilot_epoch"], pilot_id=before["pilot_owner"],
                     observation_id="revoked")
        await contend(lambda: send(app_ref, path, entry, token=developer),
                      lambda: send(app_ref, "/api/action", stale, 403, **auth))
        assert prior == dispatched
        try:
            await send(app_ref, "/api/observe", status=403, **auth)
            await send(app_ref, "/api/pilot/handover", {}, 403, **auth)
            await send(app_ref, "/api/action", stale, 403, **auth)
            assert dispatched == prior
        finally:
            await send(app_ref, path, {"run_id": run_id, "inspect": False},
                       token=developer)
        after = await send(app_ref, "/api/pilot/status", **auth)
        assert after["pilot_epoch"] > before["pilot_epoch"]
        assert not after["pilot_owner"]

    simulator.invalidate_pilot = invalidate_pilot

    async def secured_send(app, path, body=None, status=200):
        nonlocal app_ref
        app_ref = app
        if path not in routes:
            return await send(app, path, body, status)

        auth = {"token": pilot, "client": worker}
        success = 200 <= status < 300
        if success and path == "/api/pilot/handover":
            await send(app, "/api/view", status=403, **auth)

        prior = dispatched
        if success and path == "/api/action":
            for field, value in (("expected_run_id", "different"), ("pilot_run_id", "different"),
                                 ("pilot_epoch", body["pilot_epoch"] + 1)):
                await send(app, path, {**body, field: value}, 409, **auth)
            await send(app, path, body, 409, token=pilot, client=other)
            await send(app, path, body, 403, token=cockpit, client=worker)
            await send(app, path, body, 403, token=developer, client=worker)

            assert prior == dispatched
            entry = {"run_id": body["pilot_run_id"], "inspect": True}
            result = await contend(lambda: send(app, path, body, status, **auth),
                                   lambda: send(app, diagnostics, entry, 409, token=developer))
            await send(app, path, body, 409, **auth)
            assert dispatched == prior + 1 and not boundary.diagnosing
            return result
        return await send(app, path, body, status, **auth)

    return secured_send
