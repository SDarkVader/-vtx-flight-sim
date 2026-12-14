"""Native Harpie visual identity. The archived study and solver remain unchanged."""
ASSET = "/assets/harpie-3d08e6f4.glb"
SHA256 = "918dd1cd4749ad04f110c8f2a6bdc6b929a29ca4799881759eb28bf924166917"
PROJECT = "5e7479f3-656b-4d9c-bfed-2db83aee5bec"
VERSION = "3d08e6f4-feed-439b-b607-e42eb45dc630"


def instruments_and_flow(view, sim):
    """Expose the same tank reading on both seats and keep airflow off the pilot bus."""
    if sim is None:
        return view
    from harpie_study.environment import wind_velocity_enu

    fuel = view["harpie"]["propulsion"]["fuel_remaining_kg"]
    view["observation"]["fuel_kg"] = fuel
    # Compute from the plant clock, including the existing timed gust. This
    # separate display field leaves recorded poses and raw controls untouched.
    wind = wind_velocity_enu(sim.env, float(sim.data.time))
    view["harpie_airflow_enu_m_s"] = (wind - sim.com_velocity_world_m_s()).tolist()
    return view


def install():
    from vtx import harpie_live
    harpie_live.RENDER_ASSET = ASSET
    harpie_live.RENDER_ASSET_SHA256 = SHA256
