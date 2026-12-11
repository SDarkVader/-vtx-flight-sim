// The extended airport's old default is partway down the new runway.
// Keep an explicitly selected departure, including the old point, intact.
export function missionDeparture({departure, explicit, variant, environment, runway}) {
  if (environment === 'airport' && variant.startsWith('phantom') && !explicit &&
      departure[0] === -700 && departure[1] === 0) {
    const west = Number.isFinite(runway?.x0) ? runway.x0 + 15 : -3885;
    return [west, 0];
  }
  return [...departure];
}

export function playgroundDepartures(world) {
  if (world?.environment !== 'vaderland-33-playgrounds') return [];
  const survey = world.vaderland;
  const proving = survey?.proving_loop;
  const cirque = survey?.cirque_stage;
  const speedway = survey?.cathedral_speedway?.routes ?? [];
  const presets = [
    {id: 'proving-apron', name: 'Proving Apron · Grand Loop', start: proving?.start, destination: proving?.finish,
      heading: proving?.start_heading_deg, configuration: 'road'},
    ...speedway.filter(route => route.startable).map(route => ({
      id: 'speedway-' + route.id,
      name: 'Cathedral Speedway · ' + route.name + (route.id === 'jump-stage' ? ' (experimental)' : ''),
      start: route.start, destination: route.destination, heading: route.heading_deg, configuration: 'road',
    })),
    {id: 'northwest-cirque', name: 'Northwest Cirque · ledge to dry finish', start: cirque?.ledge?.center?.slice(0, 2),
      destination: cirque?.dry_finish, heading: 141, configuration: 'vtol'},
  ];
  return presets.filter(preset => [
    preset.start, preset.destination
  ].every(point => Array.isArray(point) && point.length === 2 && point.every(Number.isFinite)) &&
    Number.isFinite(preset.heading));
}


export function selectDeparturePreset(select, departure, stagedId) {
  const position = departure.join(',');
  const options = [...select.options];
  if (stagedId) {
    const index = options.findIndex(option => option.value === position && option.dataset?.playground === stagedId);
    if (index !== -1) {
      select.selectedIndex = index;
      return;
    }
  }
  select.value = options.some(option => option.value === position) ? position : 'custom';
}
