#ifndef VTX_PALETTE_INCLUDED
#define VTX_PALETTE_INCLUDED
// Peak-normalised linear sRGB from the Planckian locus at 2900 K and
// 7500 K. Surface reflectance and emitter strength stay independent.
const vec3 VTX_WORK_LIGHT = vec3(1.0, 0.45863, 0.13540);
const vec3 VTX_SKY_FILL = vec3(0.82799, 0.84160, 1.0);
// Transit, safety/identity, and obstruction signals, respectively.
const vec3 VTX_LANE_CYAN = vec3(0.058, 0.755, 1.0);
const vec3 VTX_LANE_VIOLET = vec3(0.476, 0.194, 1.0);
const vec3 VTX_AMBER = vec3(1.0, 0.389, 0.037);
const vec3 VTX_BEACON = vec3(1.0, 0.026, 0.010);
#endif
