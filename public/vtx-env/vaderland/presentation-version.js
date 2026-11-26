const BASE_WORLD = 'vaderland-33';
const BASE_VERSION = '33.1';
const BASE_HASH = '3333e153ac809f473db60750c57f181207e0378e99e078a872a9a3d854317bed';

export function isVaderlandPlaygrounds(world) {
  const base = world.vaderland?.base_environment;
  return world.id === 'vaderland-33-playgrounds' && world.version === '33.1-playgrounds-r1'
    && base?.id === BASE_WORLD && base.version === BASE_VERSION && base.sha256 === BASE_HASH;
}

export function hasVaderland33Layout(world) {
  return world.id === BASE_WORLD || isVaderlandPlaygrounds(world);
}

export function presentationVersion(world) {
  return Number(isVaderlandPlaygrounds(world) ? BASE_VERSION : world.version);
}
