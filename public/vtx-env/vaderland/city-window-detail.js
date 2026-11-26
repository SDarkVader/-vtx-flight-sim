// These helpers run after the shared VaderLand shader's noise2 function.
export const cityWindowDetail = `
float cityWindowDistantWeight(vec2 bays, vec3 toCamera) {
  // Differentiate the continuous bay coordinate. Differentiating fract(bays) would
  // overestimate footprints at bay edges and introduce bands during camera motion.
  vec2 footprint = fwidth(bays);
  float unresolved = smoothstep(.28, .93, max(footprint.x, footprint.y));
  float skyline = .62 * smoothstep(370. * 370., 1100. * 1100., dot(toCamera, toCamera));
  return max(unresolved, skyline);
}

vec3 cityWindowDistantShell(vec2 metres, float parcelSeed, vec3 cladding, vec3 reflectedSky,
                           float glassCoverage, float occupancy, float nightWeight) {
  // Several neighbouring bays share a lit or dark tenant area. Sample the field
  // continuously in facade metres so distant groups do not flash from pane to pane.
  vec2 tenants = metres / vec2(17., 11.) + parcelSeed * vec2(29.31, 17.71);
  float occupiedGroup = smoothstep(.25, .76, noise2(tenants));
  float warmParcel = smoothstep(.11, .76, parcelSeed);
  vec3 roomLight = mix(vec3(.096, .109, .130), vec3(.263, .123, .046), .59 + .33 * warmParcel);
  vec3 glazing = vec3(.012, .019, .032) + reflectedSky * vec3(.20, .25, .36);
  glazing += roomLight * nightWeight * occupancy * (.10 + .90 * occupiedGroup);
  return mix(cladding, glazing, glassCoverage);
}
`;
