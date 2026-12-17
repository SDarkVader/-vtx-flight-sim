import os
from functools import wraps
from secrets import token_hex

import pilot_boundary


def secure(simulator, send):
    cockpit = os.environ["VTX_CLOUD_ACCESS_TOKEN"]
    pilot, developer, worker, other = (token_hex(32) for _ in range(4))
    original = simulator.invalidate_pilot
    pilot_boundary.install(simulator, cockpit, pilot, developer)
    routes = {"/api/pilot/status", "/api/pilot/handover",
              "/api/action", "/api/observe"}
    app_ref = None

    @wraps(original)
    async def invalidate_pilot():
        assert app_ref is not None
        auth = {"token": pilot, "client": worker}
        before = await send(app_ref, "/api/pilot/status", **auth)
        run_id = before["run_id"]
        path = "/api/native/diagnostics"
        await send(app_ref, path, {"run_id": run_id, "inspect": True},
                   token=developer)
        try:
            await send(app_ref, "/api/observe", status=403, **auth)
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

        if success and path == "/api/action":
            await send(app, path, body, 409, token=pilot, client=other)
            await send(app, path, body, 403, token=cockpit, client=worker)
            await send(app, path, body, 403, token=developer, client=worker)

        result = await send(app, path, body, status, **auth)
        if success and path == "/api/action":
            await send(app, path, body, 409, **auth)
        return result

    return secured_send
