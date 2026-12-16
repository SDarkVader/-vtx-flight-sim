"""Check prompt release of the geometry tree during consecutive aircraft selections."""


def test_manifest_walk_releases_phantom_geometry_before_cyclic_gc():
    import gc
    import weakref
    from vtx.phantom.params import Params

    was_enabled = gc.isenabled()
    gc.disable()
    try:
        params = Params("phantom-a10d")
        reference = weakref.ref(params)
        assert params.manifest_coverage()
        del params
        assert reference() is None
    finally:
        if was_enabled:
            gc.enable()
